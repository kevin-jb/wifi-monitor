#!/bin/bash
# Builds "build/WiFi Monitor.app". macOS grants Location permission only to a
# signed app bundle, so running the bare executable is not enough.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product WifiMonitor
# The helper for desktop AI apps. Its library takes a few minutes the first time.
swift build -c release --package-path Connector --product WifiConnector
app="build/WiFi Monitor.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Helpers"
cp "$(swift build -c release --show-bin-path)/WifiMonitor" "$app/Contents/MacOS/"
cp "$(swift build -c release --package-path Connector --show-bin-path)/WifiConnector" "$app/Contents/Helpers/"
cp Support/Info.plist "$app/Contents/Info.plist"
cp Support/Logo/WiFi-Monitor.icns "$app/Contents/Resources/"
cp -R Support/Fonts "$app/Contents/Resources/Fonts"

# "-" signs for this Mac only. Set SIGN_IDENTITY to an Apple Development
# certificate to stop macOS asking for permissions again after each rebuild.
# The helper first, because the app's signature covers it.
codesign --force --sign "${SIGN_IDENTITY:--}" "$app/Contents/Helpers/WifiConnector"
codesign --force --sign "${SIGN_IDENTITY:--}" "$app"
echo "Built $app"
