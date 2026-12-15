#!/bin/bash
# Build and install BattMan to ~/Applications, the copy the login LaunchAgent
# (~/Library/LaunchAgents/app.battman.launch.plist) opens at startup.
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build.sh
DEST="$HOME/Applications/BattMan.app"
osascript -e 'quit app id "app.battman.mac"' 2>/dev/null || true
sleep 1
rm -rf "$DEST"
ditto build/BattMan.app "$DEST"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST"
open "$DEST"
echo "Installed $DEST"
