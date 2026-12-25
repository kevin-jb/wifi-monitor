# Roaming page

**Why:** devices hold on to distant access points. The Mac's measurements show where that
happens, and UniFi knows the settings behind it and where the other devices are. Neither is
enough alone.

**Goals:** one page, "Roaming", with four parts: what to change (ranked, with the reason and
where to find it in UniFi), the Wi-Fi settings that affect roaming, the rooms where the Mac
was on the wrong access point, and which access point each device is on.

**Not goals:** changing settings, or knowing about devices while the app is closed.

**Rules**
- A setting ranks higher when measurements show the problem it affects.
- A device that never switches is flagged only if its signal is weak too. A TV should stay put.
- Signal strength of other devices comes only from the older endpoints. Without it, the page
  shows which access point each device is on and says what's missing.
- UniFi's answer about a Wi-Fi network can include its password. It's dropped while reading,
  and never stored or shown. Device names and history stay in memory only.
- Devices are checked once a minute while the app is open.

**Approaches**
- A page of its own (chosen): roaming needs settings, rooms and devices side by side.
- More cards under Suggestions: less to build, but no place for settings or devices.

**Plan**
1. `UniFi.swift`: read Wi-Fi networks, wireless devices and the official power mode.
2. `Roaming.swift`: device history and the analysis, all plain thresholds, with tests.
3. `AppModel`: check devices once a minute. `RoamingView`: the page. Demo data, README.
