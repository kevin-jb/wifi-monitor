# AI Analysis mode: implementation plan

26 December 2026. Written against version 0.4.0 (commit `a2b0c86`) and the "AI Analysis mode requirements" doc. IDs such as S1 and P10 are that doc's.

## Summary

The work is 20 pull requests in three releases, plus three checks that settle the riskiest unknowns early.

| Release | You get | Pull requests |
|---|---|---|
| 0.4.1 | The existing report stops showing parts of hardware addresses | 1 |
| 0.5.0 (phase 1) | Guided scan, home form, review screen, export for any agent | 2 to 8 |
| 0.6.0 (phase 2) | Connector for the Claude and ChatGPT desktop apps, tracked AI fixes, re-scan, extra UniFi data | 9 to 15 |
| 0.7.0 (phase 3) | Analysis inside the app with your own API key | 16 to 20 |

Three choices shape the rest:

- **Test the package before building screens for it.** After PR 4 the demo home's package exists as a file. Paste it into Claude and ChatGPT then. If they miss the expected conclusions, only the package and its instructions need to change.
- **Private data is left out by construction, not filtered out at the end.** The package has its own types with no field for an address or a neighbour's name, and names are replaced before any text is written.
- **The connector never opens your measurements.** The app writes finished, reviewed packages to a separate folder, and the helper can read only that folder.

## Decisions needed from you

Work can start without these. Each has a default that the plan assumes.

| Question | Default in this plan | Needed before |
|---|---|---|
| Is the app only for you, or for others too? | For you and people who build it themselves, as today. For anyone else, the app and helper need an Apple Developer ID and notarization. | PR 9 |
| Is pay-per-use API billing acceptable? | Decide after using the connector. If it's enough, stop at 0.6.0. | PR 16 |
| Should the app try to join Sign in with ChatGPT? | No. It's limited to selected partners. | PR 16 |
| Several spots in one large room, or a garden? | Add each spot as its own room, such as "Living room, sofa". No new code. | PR 2 |
| May the agent save its fix list through the connector? | No. The helper stays read-only and you paste the reply. | PR 9 |

## Where this plan differs from the requirements

Reading the code and running it turned up these points. The requirements doc should be updated to match if you agree.

| ID | Finding | What the plan does |
|---|---|---|
| P10 | The report leaks addresses in a second place. When two access points have the same name, `UniFiClient.snapshot` adds the last two bytes of the address, as in `U6 Pro (10:00)`. In a test with the demo home this appeared 11 times in one report. | Fixes both in PR 1 |
| P2 | Some internal finding IDs contain address bytes: `own-overlap-` IDs hold four from each access point. | The package never includes internal IDs |
| P3 | Access points are often named after rooms. Replacing room names with numbers would still show "Office". | The same switch replaces access point names, and room names inside your own notes |
| D2 | A unit and a time on every single value would break the size target in D4. | The unit is in the field name (`signal_dbm`) and the time is on each record |
| D4 | A busy 10-room package is about 87 KB as compact JSON but 150 KB when indented. | Compact JSON. The Markdown tables are for people. |
| D5 | Swift's JSON encoder silently drops missing values. | A wrapper type writes `"unknown"`, and a test compares the fields of a full and an empty package |
| S8 | The app only notices Wi-Fi joins that happen while it's open. | If it was opened less than 10 minutes ago, it says it can't tell |
| S12 | Minimum RSSI may be readable after all. A widely used UniFi library lists `min_rssi_enabled` in a reply that the app already fetches (`stat/device`). | Check A confirms it. Otherwise it stays "unknown". |
| L2 | "Open one measurement" would add nothing if the package already holds that measurement. | It also returns the individual readings, which appear in the review screen as their own kind of data |
| C5 | Both providers can count tokens, but only by receiving the package first. | Shows the size in KB, worked out on the Mac |
| P8 | OpenAI's Responses API stores replies for at least 30 days unless told not to. | Always sends `store: false` |

## Design

### Where the code goes

`WifiCore` has no Apple-only code and its 98 tests run on Linux in under a second. Everything that can be wrong in a subtle way goes there. Views stay thin, because only the Mac jobs in CI can compile them.

| Place | New files |
|---|---|
| `Sources/WifiCore` | `HomeProfile`, `HomeScan`, `ShareNames`, `ScanPackage`, `PackageBuilder`, `PackageAudit`, `AgentInstructions`. Phase 2: `AgentReply`, `Analysis`, `SharedFolder`, `MCPServer`. Phase 3: `AgentProvider`, `ClaudeProvider`, `OpenAIProvider`. |
| `Sources/WifiConnector` (phase 2) | `main.swift` only: reads a line, passes it to `MCPServer`, writes the answer |
| `Sources/WifiMonitor` | `ScanModel`, `Views/AnalysisView`, `Views/ScanView`, `Views/HomeForm`, `Views/PackageReview`. Phase 2: `Views/ConnectorSetup`, `Views/AIFixCards`. Phase 3: `System/AgentTransport`, `Views/ProviderSetup`. |

`AppModel` is already 567 lines. The scan gets its own `ScanModel`, which asks `AppModel` to measure, record and read UniFi. For that, `AppModel.measure` is split so that its work can be awaited: today it starts a task and returns nothing.

### Saved files

New data goes in new files, all in the app's existing folder:

| File | Contents |
|---|---|
| `data.json`, `recordings/` | As today, unchanged |
| `home.json` | Home, limits, problems, and facts about each room by room ID |
| `scans/<id>.json` | One scan: its steps, links to measurements and recordings, both UniFi readings, and its short IDs |
| `scans/<id>.package.json` | The exact package last exported or sent |
| `analyses/<id>.json` | Phase 2: a reply, its fixes and what became of them |
| `shared/` | Phase 2: the only folder the connector's helper touches |

`data.json` stays as it is for two reasons. Version 0.4.0 drops fields it doesn't know the next time it saves, and the file is rewritten after every small change.

### The scan

```swift
public struct HomeScan: Codable, Identifiable {
    public enum Kind { case quick, full, recheck }
    public struct Step {
        public enum Task { case room(UUID, speedTest: Bool), walk }
        public enum State { case pending, done(UUID), skipped(String), failed(String) }
    }
    public var id: UUID
    public var number: Int            // "scan-4"
    public var kind: Kind
    public var started: Date, ended: Date?
    public var steps: [Step]          // the router's room first
    public var watch: UUID?           // an attached Drop Monitor recording
    public var unifi: [UniFiSnapshot] // at the start and the end
    public var warnings: [Warning]    // S8, as they were at the start
    public var index: PackageIndex    // room-3 -> UUID, never shared
}
```

- The scan is saved after every step, so pausing and quitting need no special code. A measurement cut off by quitting leaves its step pending.
- Whether it's running, unfinished, finished or too old to resume is worked out from its steps and start time.
- Scan measurements are ordinary room measurements, so Rooms and Suggestions update as they do today.
- The package is always rebuilt from saved data, so a measurement later marked as a test drops out by itself (D7). Deleted rooms are listed under gaps.

### From measurements to package

```mermaid
flowchart LR
  A[Saved data] --> B[ShareNames<br/>replace names]
  B --> C[Existing rules<br/>write findings]
  B --> D[PackageBuilder<br/>own types, short IDs]
  C --> D
  D --> E[PackageAudit<br/>last check]
  E --> F[Review screen]
  F --> G[Export]
  F --> H["shared/ folder"]
  F --> I[Provider]
```

1. **`ShareNames`** gives every room and access point the name that may leave the Mac. Unnamed access points become "Access point A", "B" and so on.
2. **The existing `Diagnosis` runs again with those names.** Its text is then clean from the start, with nothing to search and replace. I tried this on the demo home: the same 14 findings, no address and no original name in any text.
3. **`PackageBuilder`** fills types that have no field for an address, a network name or a host. It never embeds `WifiSample`, `HeardNetwork`, `AccessPoint` or `PingResult`, which do.
4. **`PackageAudit`** searches the finished text for anything shaped like an IP or hardware address and refuses to continue if it finds one. Your own notes are the only free text, so addresses and known network names in them are replaced first, and the review screen marks where.

### The package

```json
{"version":1,"scan":"scan-4","times":"local",
 "home":{"type":"house","size_m2":140,"floors":2,"walls":"brick","plan_down_mbps":500,"plan_up_mbps":"unknown"},
 "limits":{"owns_home":true,"drilling_ok":false,"new_cable_ok":true,"budget":"unknown","must_stay":"unknown"},
 "rooms":[{"id":"room-3","name":"Office","floor":"First","use":"Video calls","router":false,"access_point":"ap-2","network_socket":"unknown"}],
 "measurements":[{"id":"m-3","room":"room-3","measured_at":"2026-12-26T10:41:07",
   "signal_dbm":{"typical":-73,"worst":-75,"spread":2},"band":"5 GHz","channel":44,"access_point":"ap-1",
   "router_ping":{"sent":70,"lost_percent":2,"delay_ms":{"typical":9.5,"worst":17.5,"spread":8}},
   "speed":{"down_mbps":118,"up_mbps":30},"flags":[]}],
 "findings":[{"id":"finding-1","kind":"sticky","rooms":["room-3"],"text":"…","rule":"Another of your access points is at least 10 dB stronger on the same or a faster band.","seen":3,"checks":5}],
 "gaps":[{"what":"walk","why":"skipped by the user"}]}
```

- Other sections: `problems`, `access_points`, `radio_view`, `walk`, `drops`, `network`, `history`.
- **Typical** is the median. **Worst** is the weakest signal or the 95th percentile of delay. **Spread** is the distance between the 10th and 90th percentiles.
- Neighbours are only a count and a strongest signal per channel, for channels where something was heard.
- Times are local, without a time zone, so they match a provider's log without saying where you live.
- Each of the 30 kinds of finding gets a one-line `rule`, kept next to its threshold in `Diagnosis.swift`. A test fails if one is missing.
- The package lists its kinds of data. Phases 2 and 3 compare that list with what you approved, and ask again if something is new (P1).

### The reply

Phase 1 asks for this content under fixed headings. Phase 2 adds the same as a JSON block at the end, which the app reads. Phase 3 requires it as the whole reply.

| Part | Fields |
|---|---|
| Summary | `summary` |
| Causes | `text`, `evidence`, `confidence` |
| Fixes, up to seven | `title`, `change`, `setting`, `access_point`, `rooms`, `why`, `evidence`, `confidence`, `effort`, `cost`, `check`, `risk`, `undo` |
| Missing data | `test`, `room`, `why` |

`setting` is a fixed list (minimum RSSI, Fast Roaming, security, Band Steering, power, channel, width, placement, hardware, provider, other). If it names one that can disconnect devices and `risk` is empty, the app adds its own warning (F3).

## Checks to run early

These need your hardware or accounts, so I can prepare them but you run them.

| Check | What you do | What it settles | Do it |
|---|---|---|---|
| **A. UniFi** | Run `scripts/probe-unifi.sh`. It only sends `GET` requests, asks for the key without showing it, and prints field names and on/off values, never passwords or device names. | Whether your key can read Wi-Fi settings (S12), other devices (S11), device types (P4) and minimum RSSI | Any time before PR 14 |
| **B. Connector** | Add a tiny test helper to both desktop apps and ask each to use it. | Whether it works in ordinary ChatGPT chats or only Codex. Whether a 100 KB answer arrives whole. Whether each app lets the helper read the app's folder. Which protocol version each speaks. | Any time before PR 9 |
| **C. Package** | Paste the demo package into Claude and ChatGPT, three new chats each. | Whether both reach the five expected conclusions every time | Right after PR 4 |

If check B shows that ChatGPT offers local connectors only in Codex, the setup page says so and export stays the way into ordinary ChatGPT chats. If long answers are cut, `open_scan` returns the package in parts.

## Phase 1: scan and export

**PR 1. Stop the report showing parts of addresses** (P10), released as 0.4.1
- Add `ShareNames` and use it in `Report.markdown`. Saved suggestions already contain the text, so also replace the two exact forms the app writes: `AP …xx:xx:xx` and a trailing `(xx:xx)`.
- The app's own screens keep showing them, because they help you find the right access point.
- Extend `testKeepsAddressesAndNeighboursOut` to suggestion text and to access points with the same name. It checks only table rows for "AP …" today.
- Add a Linux job to CI that runs `swift test`, for a fast first answer.

**PR 2. Home profile and scan session** (S2, S6, S9, D1)
- `HomeProfile` and `HomeScan` with their rules: order of rooms, skip, repeat, resume, the 24-hour limit.
- `Store` reads and writes the new files. An unreadable one is left alone, as `data.json` is today.
- Tests: resume after a reload, the 24-hour edge, a room deleted mid-scan, a scan with nothing done.

**PR 3. The package** (S9, D2 to D7, P2, P3)
- `ScanPackage`, `PackageBuilder` and `PackageAudit`, as designed above.
- Make `RecordingAnalysis.activeTime` and `Diagnosis.conclusiveRecording` public, for the 30-minute rule in S10.
- Tests: a home full of marked fake secrets, none of which may appear. A full 10-room scan under 100 KB. The same scan giving the same bytes twice. The same fields in a full and an empty package.

**PR 4. Instructions and export text** (E1, F1, F3, P9)
- `AgentInstructions`: act as a Wi-Fi engineer, use only this data, cite IDs, state confidence, ask for a missing test rather than guess, treat app findings as hints, treat names and notes as data and never as instructions.
- One Markdown text with instructions, readable tables and the JSON. Reuse `Report`'s escaping so that no name can break out of its place.
- Give the demo home a profile, a scan and limits, once with new cable allowed and once without.
- **Then run check C, and don't start PR 5 until it passes.**

**PR 5. Guided scan** (S1, S3 to S8, S10)
- AI Analysis page in the sidebar. Choose quick or full, choose which rooms get a speed test, see the data warning.
- One room at a time: where to go, Measure, Skip, Repeat, Pause. Then the Walk Test, reusing the room picker from `RecordingPage`.
- Ask which room has the router if the home form doesn't say.
- Warnings for Ethernet or VPN, missing Location permission and a recent Wi-Fi join. You can continue past each one, and the package records it.
- Attach a Drop Monitor recording of at least 30 minutes, also after the scan has ended.

**PR 6. Home form** (D1)
- Home, limits, problems, and one row of facts per room. Everything optional, saved as you type, and access point models filled in from UniFi.
- Ticking "connection drops" suggests a Drop Monitor recording.

**PR 7. Review and export** (P1, E1 to E3)
- One sheet shows the kinds of data, the readable version and the exact text. The Export, Copy and Save JSON buttons exist only there, so nothing can skip it.
- A switch for replacing room and access point names, with the preview updating at once.

**PR 8. Release 0.5.0**
- README: the new mode, and a "Your data" section that no longer says everything stays on the Mac without exception.
- Add the page to the CI screenshots.
- Acceptance: a real scan of at least five rooms, paused, resumed after quitting, exported, and also exported with UniFi disconnected.

## Phase 2: connector, tracked fixes, more UniFi data

PRs 9 and 10, 11 to 13, and 14 are three separate strands. Any can go first, but the connector is what this phase is for.

**PR 9. Shared folder and helper** (L2, L3, L4, L7)
- The app writes each shared scan to `shared/` as a finished package plus its individual readings. Turning the connector off empties the folder.
- Rebuild or remove a shared package when a room is renamed or deleted, or a measurement is marked as a test.
- `MCPServer` offers `list_scans`, `open_scan` and `open_measurement`, all marked read-only. With nothing shared, it explains how to make or share a scan.
- **It must speak two versions of the protocol.** The current one (2026-07-28) dropped the opening `initialize` exchange and added `server/discover`. Apps that haven't moved yet still use `initialize`.
- It's about six message types, so write it in Swift without adding the project's first dependency. In CI, test it against the official JavaScript client in both versions.

**PR 10. Connector setup** (L1, L4 to L6, P1)
- Ship what check B confirmed (L1). `build-app.sh` builds and signs the helper before the app, and makes the one-click bundle for Claude Desktop: a zip with a manifest and the helper.
- For ChatGPT, copy the helper to a fixed place in the app's folder and show the command to paste under Settings > MCP servers.
- Setup pages show the review screen first, and say plainly that what the agent reads goes to Anthropic or OpenAI.
- Share all scans or chosen ones. Show when each app last read one, from a small log that the helper keeps.
- Claude Desktop keeps its own copy of the helper. Packages carry a format number, so an old copy can say that it needs updating.

**PR 11. Read a pasted reply** (E4, F1 to F3, F7)
- `AgentReply` finds the JSON block, reads it leniently and flags IDs that aren't in the package. Anything unreadable is kept as a note.
- `Analysis` keeps the reply, the date, the provider and the exact package.
- Tests: real replies saved from both agents, a reply with no block, one cut in half, one citing IDs that don't exist.

**PR 12. AI fixes in the app** (E4, F2 to F4, F7, F8)
- Paste button on the scan. Fixes appear in Suggestions marked **From AI**, with I Fixed It and Dismiss. They don't count towards the sidebar badge, since they often repeat a problem already counted.
- `IssuePanel` takes a title instead of an `IssueState`, so both kinds of card share it.
- Clicking a cited ID opens the room, recording or UniFi reading behind it. This needs the selected page to move from `ContentView` into the model.
- Past analyses with Delete, and a sample one in demo mode.

**PR 13. Re-scan and requested tests** (F5, F6)
- After I Fixed It, offer a scan of only the affected rooms. `RoomComparison.around` already gives better, same or worse with the 8-point threshold.
- Turn "I need a test" into a button that starts that test.
- Fixes tried through AI join the package's history, with their results.

**PR 14. More from UniFi** (S11, S12, P4, P5)
- Read Wi-Fi settings only during a scan. Decode them straight into a type that has only the named fields. The usual `JSONValue` route would hold the Wi-Fi password in memory, because UniFi sends it in the same record.
- Keep other devices only as type, band, access point and signal. UniFi gives a number for the type, so any number the app doesn't know becomes "unknown type".
- Check A decides the exact fields. Whatever the console refuses is listed under gaps.

**PR 15. Release 0.6.0**
- README, and the phase 2 acceptance list from the requirements, done with both desktop apps.

## Phase 3: agent in the app

Start only if you decide that pay-per-use is worth it.

**PR 16. Providers** (C2, C4, C6)
- `AgentProvider` builds requests and reads answers, with no networking, so recorded answers test it on Linux.
- One reply schema for both. Every field is required and "nothing" is written as `null`, which both accept. The app enforces the limit of seven fixes, not the schema.
- Retry once if the reply is invalid or cut short, never after a refusal. Then show it as plain text.

| Shown to you | Claude | ChatGPT |
|---|---|---|
| Wrong key | 401 | 401 |
| No credit | 402 `billing_error` | 429 `insufficient_quota` |
| Too many requests | 429 | 429 `rate_limit_exceeded` |
| Provider is busy | 500, 529 | 5xx |
| Key or model not allowed | 403, 404 | 403, 404 |
| Reply cut short | `max_tokens` | `incomplete` |
| Declined to answer | `refusal` | `refusal` |
| No internet, timeout | From the Mac | From the Mac |

OpenAI uses 429 for both no credit and too many requests, so the code has to look inside the error.

**PR 17. Keys and connection** (C1, P6 to P8)
- `AgentTransport` is separate from `ConsoleTransport`. It accepts only the two providers' hosts, refuses redirects and keeps no cache or cookies.
- `Keychain` is keyed by UniFi route today. Generalise it, with one entry per provider, deleted on Disconnect.
- Test asks for the provider's list of models, which costs nothing. It shows that the key works, not that there's credit, and the page says so.
- The list also fills a model picker, so a retired model doesn't strand an app that you built yourself.

**PR 18. Analyze** (C3 to C7, P1)
- Review, then Analyze with progress and Cancel. Show the size and that the provider charges you.
- Stream the reply and time out on silence, not on total time, because an analysis can take minutes.
- On any failure keep the scan and offer Export.
- Automatic analysis after a full scan is off by default, and still stops for review if the package has a new kind of data.

**PR 19. Follow-up questions** (C8)
- Keep the conversation on the Mac and send all of it each time, because nothing is stored at the provider. Send the provider's own earlier blocks back unchanged.
- Mark the package for caching, so that later questions cost less.

**PR 20. Release 0.7.0**
- README, then trigger every failure on purpose with each provider and check that the scan is kept.

## Testing

| What | How |
|---|---|
| Scan rules, package, reply reader, protocol, provider answers | Unit tests in `WifiCore`, on Linux and Mac |
| Nothing private leaves | Marked fake secrets in every field that could hold one: addresses, network names, a password, a serial number, device names. The test searches the final bytes of each route, not the types. |
| Helper | CI runs the built program against the official client, with sharing on, off and for a scan that isn't shared |
| Screens | CI screenshots in demo mode, and your own Mac for real scans |
| Quality of the advice | The demo home's five expected conclusions. Repeat whenever the instructions or the package change, because no unit test can catch a worse answer. |

The five expected conclusions:

1. **Office:** the Mac is holding on to the wrong access point. No new hardware needed.
2. **Garage:** a real coverage gap, which needs a closer access point.
3. **Bedroom:** the Mac is on the slow band.
4. **Hallway access point:** lowering its 2.4 GHz power comes early, because it may help with several problems.
5. **Office access point:** connect it by cable, but only when the limits allow one.

A cloud session can build and test `WifiCore` and the helper. It can't build the Mac app, so changes to views are only proven by CI and by you.

## Risks

| Risk | What limits it |
|---|---|
| Agents give poor advice from this data | Check C comes before any screen is built |
| ChatGPT limits local connectors to Codex | Check B comes before the connector is built. Export works regardless. |
| UniFi refuses the extra data | Check A. Both are additions, and the package lists what's missing. |
| A later change adds private data to the package | The secrets test covers every route, and a new kind of data asks for approval again |
| Instructions hidden in a network or device name | Neighbours' names never enter. Other text is marked as data, and the agent has nothing it could run or change. |

## Coverage

| Requirements | Pull requests |
|---|---|
| S1, S3, S4, S5, S7, S8, S10 | 5 |
| S2, S6, S9 | 2, with 3 and 5 |
| S11, S12 | 14 |
| D1 | 2, 6 |
| D2, D3, D4, D5, D6, D7 | 3 |
| E1, E2, E3 | 4, 7 |
| E4 | 11, 12 |
| L1, L5, L6 | 10 |
| L2, L3, L4, L7 | 9, with 10 |
| C1 | 17 |
| C2, C4, C6 | 16, with 18 |
| C3, C5, C7 | 18 |
| C8 | 19 |
| F1, F3 | 4, 11, 12 |
| F2, F4, F7, F8 | 11, 12 |
| F5, F6 | 13 |
| P1 | 7, 10, 18 |
| P2, P3 | 3, 7 |
| P4, P5 | 14 |
| P6, P7, P8 | 17 |
| P9 | 4 |
| P10 | 1 |

## What was checked, and what wasn't

**Run on this code:** all 98 tests on Linux with Swift 6.1. Both address leaks, the finding IDs, the dropped missing values and the name replacement, using throwaway tests on the demo home. The package size is an estimate from made-up data with 10 rooms, 6 access points and 100 drops.

**Read in official packages:** the MCP versions and message shapes (`@modelcontextprotocol/server` 2.6.0), the bundle manifest (`@anthropic-ai/mcpb` 2.1.2), and OpenAI's storage default and reply format (`openai` 7.82.1).

**Not confirmed:**

- The exact UniFi field names. Search results for [Ubiquiti's documentation](https://developer.ui.com/network/v10.1.84/getwifibroadcastdetails) show `bandSteeringEnabled` and `bssTransitionEnabled`, but not a clear name for Fast Roaming. I couldn't open the page or the spec from here.
- `min_rssi_enabled` and the device type numbers. They come from `aiounifi`, a third-party library, not from Ubiquiti.
- [ChatGPT's setup steps](https://learn.chatgpt.com/docs/extend/mcp?surface=desktop) and OpenAI's error codes. These come from search results, not from the pages themselves.
