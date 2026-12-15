#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
APP="$PWD/build/BattMan.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Assets/BattMan-icon.png "$APP/Contents/Resources/BattMan-icon.png"
cp Assets/BattMan.icns "$APP/Contents/Resources/BattMan.icns"
swiftc -O -target arm64-apple-macosx13.0 Sources/BattMan.swift -o "$APP/Contents/MacOS/BattMan" -framework SwiftUI -framework AppKit -framework IOKit -framework UserNotifications -lsqlite3
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>BattMan</string>
<key>CFBundleIdentifier</key><string>app.battman.mac</string>
<key>CFBundleName</key><string>BattMan</string>
<key>CFBundleDisplayName</key><string>BattMan</string>
<key>CFBundleIconFile</key><string>BattMan</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.2.1</string>
<key>CFBundleVersion</key><string>4</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --deep --sign - "$APP"
echo "Built $APP"
