#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build "$@" -c release --product CommonFind
app=dist/CommonFind.app
mkdir -p "$app/Contents/MacOS"
cp "$(swift build "$@" -c release --show-bin-path)/CommonFind" "$app/Contents/MacOS/CommonFind.new"
mv "$app/Contents/MacOS/CommonFind.new" "$app/Contents/MacOS/CommonFind"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>CommonFind</string>
<key>CFBundleName</key><string>CommonFind</string>
<key>CFBundleIdentifier</key><string>org.commonfind.desktop</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.10.1</string>
<key>CFBundleVersion</key><string>13</string>
<key>NSSpeechRecognitionUsageDescription</key><string>CommonFind uses on-device speech recognition to search spoken words in recordings in your selected folders.</string>
<key>LSUIElement</key><true/>
<key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "$app"
