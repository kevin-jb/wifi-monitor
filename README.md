<img src="Support/Logo/WiFi-Monitor-Icon-1024.png" alt="WiFi Monitor logo" width="128">

# WiFi Monitor

A Mac app that measures your Wi-Fi room by room, finds out what's wrong, and suggests what to try. If you like, it prepares everything for an AI to look at. It never changes a setting on your Mac or your network.

## Build and open it

You need macOS 27 or later and Apple's developer tools. Install them once:

```bash
xcode-select --install
```

Build the app. The first time takes a few minutes:

```bash
./scripts/build-app.sh
```

Open it:

```bash
open "build/WiFi Monitor.app"
```

To look around with made-up data first:

```bash
open -n "build/WiFi Monitor.app" --args --demo
```

macOS asks for up to two permissions:

| Permission | Why |
|---|---|
| Location | macOS hides network and access point names from apps without it. The app never reads your location. |
| Local Network | Measuring delay to your router, and reading directly from your UniFi console. |

macOS may ask again after you rebuild, because the app is signed for your Mac only. If you have an Apple Development certificate, set `SIGN_IDENTITY` to its name when you build.

## Find a problem

1. **Rooms.** Add your rooms. Take the Mac to each one, put it where you normally use it, and press Measure. Start in the room with the router, which gives the others something to compare with. Each takes up to a minute with the speed test, about 20 seconds without. It ends with a scan for your access points, and the room shows a warning if your Mac hadn't switched to a much stronger one.
   If Wi-Fi differs within a room, open its **Details** and press **Add Spot**. Each spot, such as the kitchen's table and its balcony door, is measured and scored on its own. The room gets the score of its lowest spot.
2. **Walk Test.** Press Start and carry your Mac from room to room, clicking each room or spot as you get there. Stay about 40 seconds: after 30 the app scans, then says when to move on. For each room you see the signal, how long your Mac took to switch access points, if it did, and whether a much stronger one was available.
3. **Drop Monitor.** Leave it running while you work or overnight. It records each drop and each slow or patchy stretch, and whether Wi-Fi or your internet service caused it.
4. **Suggestions.** Read what was found, with the numbers behind it. Change one thing, press **I Fixed It** and note what you changed, then measure the same rooms again to compare before and after.

The speed test is Apple's `networkQuality`. It can use several hundred megabytes per room on a fast connection.

To compare your access points from one spot, press Scan on the **Live** page. It lists how strongly your Mac hears each one. Scanning can briefly interrupt calls, so the page only does it when you ask.

## Keep track of suggestions

A suggestion stays until you say what became of it. When a new check no longer sees the problem, the app asks:

| Choice | What it does |
|---|---|
| I Fixed It | Saves what you changed and compares every room before and after. The suggestion reopens if the problem is seen again. |
| Keep Tracking | It's still real. The suggestion stays open with its history, such as "Seen in 3 of 5 checks". |
| That Was a Test | Ignores that measurement or recording for suggestions, scores and comparisons. It stays in the history, where you can undo this. |
| Dismiss | Hides the suggestion, even if the problem is seen again, until you restore it. |

Only a check that could have seen a problem counts. Measuring the kitchen says nothing about the office, and a Drop Monitor recording has to run for at least 30 minutes to suggest that a problem is gone.

Turning Wi-Fi off and on makes your Mac pick an access point afresh, which can hide a roaming problem. If the app is open when that happens, measurements in the next 10 minutes don't count as a sign that such a problem is gone.

## Ask an AI

The app's own suggestions follow fixed rules. An AI can look at everything together, such as one cause behind three problems, or a fix that fits a rented home. The app makes a **package** for that, which works with Claude, ChatGPT and others:

1. Open **AI Analysis**. Say what you know about your home, what's possible and what bothers you. Every answer is optional.
2. Press **New Scan…** for a guided scan of your whole home, and follow the steps. When you finish it, its package opens. To use what you've already measured instead, press **Review a New Package**.
3. Look through the package. You see each kind of data, a readable version and the exact text.
4. Press **Copy for AI** and paste it into a new chat. If it's long, use **Export for AI** and attach the file. **Save JSON** gives you only the data.
5. Copy the AI's whole answer, open **AI Analysis** again and press **Paste a Reply…**. Its fixes appear in **Suggestions**, marked "From AI".

The instructions for the AI are inside the package, so you don't have to write any. They also ask for the advice as a block of data at the end, which is what the app reads. Without it, the reply is kept as a note.

- A **quick** scan measures every spot in about 20 seconds each. A **full** scan adds speed tests where you want them and a Walk Test.
- You can pause a scan, skip or repeat a step, and quit the app. After 24 hours it can't be continued, but you can still finish it and use what it has.
- If your connection drops, let Drop Monitor record for at least 30 minutes and attach the recording to the scan, also afterwards.
- A package never changes. Once you copy, export or save it, it's kept under its number. After new measurements, review a new one.
- An AI can be wrong. It's asked to name the measurements behind each piece of advice. Click one to see what the package says, and check it before you buy or drill anything. The app marks IDs that aren't in the package.
- If you press **I Fixed It** on an AI's fix, the app's own suggestion for the same problem is marked too.
- After **I Fixed It**, press **Measure Again**. The app takes you to the spots that the fix is about and then says better, about the same or worse for each. If your Mac has just joined Wi-Fi, it tells you how long to wait first.
- If the AI asks for a test, open its reply and start the test there.
- A new reply from the same AI replaces its open fixes. What you fixed or dismissed stays, and every reply stays on the AI Analysis page until you delete it.
- To leave out the names of rooms, spots and access points, turn on **Replace the names** in the review. They become "Room 1", "spot A" and "Access point A".

### Without copying

The Claude and ChatGPT apps on your Mac can open packages by themselves:

1. Open **AI Analysis**, press **Set Up…** under **Desktop Apps** and turn on **Let desktop apps open my packages**. Share every package you've reviewed, or choose some.
2. If the AI may save its fixes in the app, turn on **Let an AI save its fixes here** too.
3. Follow the steps for Claude or ChatGPT on the same page.
4. Review a package and press **Share with Desktop Apps**. Then ask the AI to open it.

- Both switches are off at first. Whatever an AI reads goes to Anthropic or OpenAI, under the privacy settings of your plan there.
- The page shows when each package was last read, and by which app.
- Saved fixes appear in **Suggestions** within a few seconds, marked as new. If WiFi Monitor is closed, they appear when you open it.
- An AI can only add a list. It can't change or delete anything, and it can't open a package you don't share.
- When you turn sharing off, the copies for desktop apps are deleted. Your packages stay in the app. What an AI has already read stays with that company.

`swift run DemoPackages <folder>` writes packages of made-up homes, to see how good an AI's advice is without sharing yours.

## Connect UniFi

There are two ways, on the UniFi page:

- **Through UniFi's cloud:** create an API key at [unifi.ui.com](https://unifi.ui.com/settings/api-keys) under **Settings > API Keys** and paste it. The app finds your console. It needs internet and console firmware 5.0.3 or later, and your network's details pass through Ubiquiti's servers.
- **Directly, on this network:** create an API key on your console under **Settings > Control Plane > Integrations** (menu names vary by version). Enter it with the console's local address. This works without internet. Consoles make their own certificate, so the app shows its fingerprint and asks you once. After that it accepts only that certificate.

Each needs its own kind of key. To switch, disconnect first.

- **Read-only:** the app's connection to UniFi can only send `GET` requests, so it can't change anything. The key may be able to. A local key has the rights of the admin who created it. **Read Only** on a cloud key covers Ubiquiti's Site Manager, but Ubiquiti says the connector to your console [has no read-only mode](https://developer.ui.com/site-manager/v1.0.0/openapi.json). The app asks UniFi and warns you if the key can make changes.
- **Where the key goes:** your Mac's keychain, and over HTTPS only to `api.ui.com` or to your console, depending on which you chose.
- **What you get:** access point names, channels, retry rates and which access point your Mac is on come from Ubiquiti's official API. Airtime use, transmit power and mesh status come from older endpoints that Ubiquiti doesn't document for API keys. If your console refuses them, the app says so and carries on without them.
- **What a guided scan also reads, when it starts:** for each of your Wi-Fi networks, its bands, security type, Fast Roaming, BSS Transition and Band Steering. For each other device on Wi-Fi, its type, band, access point and signal. UniFi sends the Wi-Fi password and the devices' names along with that. The app drops them at once and never saves them. An AI doesn't see your networks' names either, only IDs such as `network-1`. Click an ID in the app to see which network it is.

## How results are judged

| Measure | Good | Fair | Poor |
|---|---|---|---|
| Signal | -65 dBm or better | -66 to -72 dBm | below -72 dBm |
| Room score | 80 or more | 60 to 79 | below 60 |

The score combines signal (45%), stability to the router (35%) and download speed compared with your best room (20%). The thresholds behind each suggestion are in `Sources/WifiCore/Diagnosis.swift`.

Results describe your Mac. Phones and smart home devices usually have weaker radios, so a room that is only fair here may be poor for them.

## Your data

Everything is kept in `~/Library/Application Support/WiFi Monitor` on your Mac. Nothing goes to an AI unless you copy or export a package or a report and give it to one, or let desktop apps open your packages. From then on, that company's privacy rules apply. The first time version 0.5.0 or later opens your data, it keeps a copy as `data-0.4.json`, because older versions don't know spots and would drop them. The tests contact your router, `1.1.1.1` (Cloudflare), `9.9.9.9` (Quad9) and Apple's speed test servers. They also ask your network's DNS servers to look up `apple.com`. Packages and exported reports leave out IP and hardware addresses, also parts of them, and neighbours' network names. In what you typed, your own network's name becomes "Home network" and others become "a neighbour's network". Two access points with the same name become "U6 Pro A" and "U6 Pro B", and one without a name becomes "Access point A". The app can't recognise people's names or other private details in what you typed, so read a package before you share it.

## Development

`Sources/WifiCore` holds the analysis and has no Apple-only code, so `swift test` also runs on Linux. On a Mac the tests need the full Xcode, because the Command Line Tools don't include XCTest. `Sources/WifiMonitor` is the Mac app.

`Connector` is the helper that desktop AI apps start to read shared packages. It's a Swift package of its own, because it's the only part that uses a library: the official one for the Model Context Protocol. `swift test --package-path Connector` builds and tests it, which takes a few minutes the first time.

To see which fields a UniFi key can read, connect UniFi in the app, then run this. It prints names and types of fields, never what texts say.

```bash
"build/WiFi Monitor.app/Contents/MacOS/WifiMonitor" --check-unifi
```

In views, write `@ViewState` instead of `@State`. Since the macOS 27 SDK, `@State` needs a plugin that comes only with the full Xcode, so it breaks the build for anyone using just the Command Line Tools.

Every colour and font is in `Sources/WifiMonitor/Views/Theme.swift`. Colour has a meaning: amber is you and what needs you, blue is the instrument, and green and red are status. Monospaced type is only for what was measured. The typefaces, [Host Grotesk](https://github.com/Element-Type/HostGrotesk) and [Atkinson Hyperlegible Mono](https://github.com/googlefonts/atkinson-hyperlegible-next-mono), are under the SIL Open Font License, with their licences in `Support/Fonts`. Only the app bundle carries them: with `swift run` you get the system's fonts.
