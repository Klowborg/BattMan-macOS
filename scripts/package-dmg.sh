#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
APP="$PWD/build/BattMan.app"
[[ -d "$APP" ]] || { echo 'Build first: ./scripts/build.sh' >&2; exit 1; }
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")
DIST="$PWD/dist"
NAME="BattMan-${VERSION}-arm64-preview.dmg"
STAGE=$(mktemp -d "${TMPDIR:-/tmp}/battman-package.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$DIST"
[[ ! -e "$DIST/$NAME" ]] || { echo "Already exists: $DIST/$NAME" >&2; exit 1; }
codesign --verify --deep --strict "$APP"
ditto "$APP" "$STAGE/BattMan.app"
ln -s /Applications "$STAGE/Applications"
cp 'distribution/Read Me.txt' "$STAGE/Read Me.txt"
hdiutil create -volname "BattMan ${VERSION} Preview" -srcfolder "$STAGE" -fs HFS+ -format UDZO "$DIST/$NAME"
hdiutil verify "$DIST/$NAME"
(cd "$DIST" && shasum -a 256 "$NAME" > "$NAME.sha256")
echo "Created $DIST/$NAME (ad-hoc signed app; not notarized)"
