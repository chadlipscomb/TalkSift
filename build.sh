#!/bin/zsh
# Builds build/TalkSift.app for Apple silicon.
#
#   ./build.sh            build
#   ./build.sh --run      build and open
#   ./build.sh --dmg      build, then make build/TalkSift-<version>.dmg
#
# Signing: with a "Developer ID Application" certificate in the keychain the
# app is signed with it and the hardened runtime, ready for notarizing.
# Without one it is signed ad hoc, which is fine for running it yourself.
# Set SIGN_IDENTITY to choose a certificate by name.
set -euo pipefail
cd "$(dirname "$0")"

# The command line tools alone cannot build this; use the full Xcode toolchain.
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

VERSION="$(tr -d '[:space:]' < VERSION)"
BUILD_NUMBER="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
APP=build/TalkSift.app

# --disable-keychain: the dependencies are public, so SwiftPM has no need to
# look up GitHub credentials (which raises a Keychain prompt and stalls).
swift build --disable-keychain -c release --arch arm64 --product TalkSift
BIN="$(swift build --disable-keychain -c release --arch arm64 --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/TalkSift" "$APP/Contents/MacOS/TalkSift"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUMBER/" App/Info.plist > "$APP/Contents/Info.plist"

# The icon: App/AppIcon.png (drawn by Tools/make-icon.swift) at every size.
ICONSET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z $size $size App/AppIcon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) App/AppIcon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application:.*\)"/\1/p' | head -1)}"
if [[ -n "$IDENTITY" ]]; then
  codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
  echo "Built $APP $VERSION ($BUILD_NUMBER), signed by $IDENTITY"
else
  codesign --force --sign - "$APP"
  echo "Built $APP $VERSION ($BUILD_NUMBER), signed ad hoc (no Developer ID certificate found)"
fi
codesign --verify --strict "$APP"

case "${1:-}" in
  --run) open "$APP" ;;
  --dmg) Tools/make-dmg.sh ;;
esac
