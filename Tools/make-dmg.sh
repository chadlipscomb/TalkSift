#!/bin/zsh
# Packs build/TalkSift.app into build/TalkSift-<version>.dmg, with a shortcut
# to the Applications folder beside it. Signs the disk image when the app is
# signed with a Developer ID.
set -euo pipefail
cd "$(dirname "$0")/.."

APP=build/TalkSift.app
VERSION="$(tr -d '[:space:]' < VERSION)"
DMG="build/TalkSift-$VERSION.dmg"
[[ -d "$APP" ]] || { echo "Build the app first: ./build.sh" >&2; exit 1; }

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/TalkSift.app"
ln -s /Applications "$STAGE/Applications"

rm -f "$DMG"
hdiutil create -volname "TalkSift" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null

IDENTITY="$(codesign -dvv "$APP" 2>&1 | sed -n 's/^Authority=\(Developer ID Application:.*\)/\1/p' | head -1)"
if [[ -n "$IDENTITY" ]]; then
  codesign --force --timestamp --sign "$IDENTITY" "$DMG"
fi
echo "Made $DMG"
