<img src="Support/Logo/WiFi-Monitor-Icon-1024.png" alt="WiFi Monitor logo" width="128">

# WiFi Monitor

A Mac app that measures your Wi-Fi room by room, finds out what's wrong, and suggests what to try. It never changes a setting on your Mac or your network.

## Build and open it

You need macOS 14 or later and Apple's developer tools. Install them once:

```bash
xcode-select --install
```

Build the app:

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
2. **Walk Test.** Press Start and carry your Mac from room to room, clicking each room's name as you enter it. Stay about 40 seconds: after 30 the app scans, then says when to move on. For each room you see the signal, how long your Mac took to switch access points, if it did, and whether a much stronger one was available.
3. **Drop Monitor.** Leave it running while you work or overnight. It records each drop and each slow or patchy stretch, and whether Wi-Fi or your internet service caused it.
4. **Suggestions.** Read what was found, with the numbers behind it. Change one thing, press **I Fixed It** and note what you changed, then measure the same rooms again to compare before and after.

5. **Roaming.** For devices that hold on to a distant access point. It combines the rooms where your Mac did that with your UniFi settings, and says what to change first and where to find it. It also shows which access point each device on your Wi-Fi is on. [Connect UniFi](#connect-unifi) to use all of it.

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

## Connect UniFi

There are two ways, on the UniFi page:

- **Through UniFi's cloud:** create an API key at [unifi.ui.com](https://unifi.ui.com/settings/api-keys) under **Settings > API Keys** and paste it. The app finds your console. It needs internet and console firmware 5.0.3 or later, and your network's details pass through Ubiquiti's servers.
- **Directly, on this network:** create an API key on your console under **Settings > Control Plane > Integrations** (menu names vary by version). Enter it with the console's local address. This works without internet. Consoles make their own certificate, so the app shows its fingerprint and asks you once. After that it accepts only that certificate.

Each needs its own kind of key. To switch, disconnect first.

- **Read-only:** the app's connection to UniFi can only send `GET` requests, so it can't change anything. The key may be able to. A local key has the rights of the admin who created it. **Read Only** on a cloud key covers Ubiquiti's Site Manager, but Ubiquiti says the connector to your console [has no read-only mode](https://developer.ui.com/site-manager/v1.0.0/openapi.json). The app asks UniFi and warns you if the key can make changes.
- **Where the key goes:** your Mac's keychain, and over HTTPS only to `api.ui.com` or to your console, depending on which you chose.
- **What you get:** access point names, channels, retry rates and which access point your Mac is on come from Ubiquiti's official API. Airtime use, transmit power and mesh status come from older endpoints that Ubiquiti doesn't document for API keys. If your console refuses them, the app says so and carries on without them.
- **For the Roaming page:** the app also reads your Wi-Fi networks' settings and, once a minute while it's open, which access point each device is on. UniFi's answer about a network can include its password. The app drops that while reading, and never stores or shows it. Device names and their history are kept only until you quit. How strong each device's signal is comes from the older endpoints too.

## How results are judged

| Measure | Good | Fair | Poor |
|---|---|---|---|
| Signal | -65 dBm or better | -66 to -72 dBm | below -72 dBm |
| Room score | 80 or more | 60 to 79 | below 60 |

The score combines signal (45%), stability to the router (35%) and download speed compared with your best room (20%). The thresholds behind each suggestion are in `Sources/WifiCore/Diagnosis.swift`.

Results describe your Mac. Phones and smart home devices usually have weaker radios, so a room that is only fair here may be poor for them.

## Your data

Everything stays in `~/Library/Application Support/WiFi Monitor`. The tests contact your router, `1.1.1.1` (Cloudflare), `9.9.9.9` (Quad9) and Apple's speed test servers. They also ask your network's DNS servers to look up `apple.com`. Exported reports leave out IP addresses and neighbours' network names.

## Development

`Sources/WifiCore` holds the analysis and has no Apple-only code, so `swift test` also runs on Linux. On a Mac the tests need the full Xcode, because the Command Line Tools don't include XCTest. `Sources/WifiMonitor` is the Mac app.

In views, write `@ViewState` instead of `@State`. Since the macOS 27 SDK, `@State` needs a plugin that comes only with the full Xcode, so it breaks the build for anyone using just the Command Line Tools.

Every colour and font is in `Sources/WifiMonitor/Views/Theme.swift`. Colour has a meaning: amber is you and what needs you, blue is the instrument, and green and red are status. Monospaced type is only for what was measured. The typefaces, [Host Grotesk](https://github.com/Element-Type/HostGrotesk) and [Atkinson Hyperlegible Mono](https://github.com/googlefonts/atkinson-hyperlegible-next-mono), are under the SIL Open Font License, with their licences in `Support/Fonts`. Only the app bundle carries them: with `swift run` you get the system's fonts.
