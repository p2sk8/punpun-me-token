#!/bin/bash
# Builds "dist/Punpun Me Token.app".
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release --product PunpunMeToken
app="dist/Punpun Me Token.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/PunpunMeToken" "$app/Contents/MacOS/Punpun Me Token"
cat >"$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Punpun Me Token</string>
  <key>CFBundleDisplayName</key><string>Punpun Me Token</string>
  <key>CFBundleIdentifier</key><string>local.punpun-me-token</string>
  <key>CFBundleExecutable</key><string>Punpun Me Token</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --options runtime --sign - "$app"
echo "Built $app"
