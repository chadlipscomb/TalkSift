#!/bin/zsh
# Publishes the version in VERSION: builds, signs with Developer ID, has Apple
# notarize the app, and attaches the disk image to a GitHub release, which is
# where installed copies look for updates.
#
# Signing and notarizing go through the Apple account that Xcode is signed in
# to, so no certificate or password has to be kept on this Mac: Xcode signs
# with a Developer ID certificate that Apple holds for the team.
#
# Needs, once per Mac:
#   1. Xcode signed in to an account in the Apple Developer Program
#      (Xcode > Settings > Accounts). Creating a Developer ID certificate
#      takes the team's Account Holder.
#   2. The GitHub CLI, signed in: gh auth login
#
# Run it with the Mac unlocked: Xcode's account cannot be read while the
# screen is locked.
#
# Set TEAM_ID to release under another team.
set -euo pipefail
cd "$(dirname "$0")"

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

VERSION="$(tr -d '[:space:]' < VERSION)"
TAG="v$VERSION"
TEAM="${TEAM_ID:-XGHPPA6WT2}"
APP=build/TalkSift.app
ARCHIVE=build/TalkSift.xcarchive
OPTIONS=build/export-options.plist
OUT=build/notarized
DMG="build/TalkSift-$VERSION.dmg"

if [[ -n "$(git status --porcelain)" ]]; then
  echo "Commit or stash changes first: a release is built from what is committed." >&2
  exit 1
fi
if gh release view "$TAG" >/dev/null 2>&1; then
  echo "$TAG is already released. Raise the number in VERSION." >&2
  exit 1
fi

./build.sh
# Notarizing needs the hardened runtime; Xcode keeps it when it signs again.
codesign --force --options runtime --sign - "$APP"

# Xcode distributes from an archive, so wrap the app in one.
rm -rf "$ARCHIVE" "$OUT"
mkdir -p "$ARCHIVE/Products/Applications"
ditto "$APP" "$ARCHIVE/Products/Applications/TalkSift.app"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")"
BUILD_NUMBER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")"
cat > "$ARCHIVE/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>ApplicationProperties</key>
  <dict>
    <key>ApplicationPath</key><string>Applications/TalkSift.app</string>
    <key>Architectures</key><array><string>arm64</string></array>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
    <key>SigningIdentity</key><string>-</string>
    <key>Team</key><string>$TEAM</string>
  </dict>
  <key>ArchiveVersion</key><integer>2</integer>
  <key>CreationDate</key><date>$(date -u +%Y-%m-%dT%H:%M:%SZ)</date>
  <key>Name</key><string>TalkSift</string>
  <key>SchemeName</key><string>TalkSift</string>
</dict>
</plist>
EOF
cat > "$OPTIONS" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>developer-id</string>
  <key>destination</key><string>upload</string>
  <key>signingStyle</key><string>automatic</string>
  <key>teamID</key><string>$TEAM</string>
</dict>
</plist>
EOF

# Signs with Developer ID and sends the app to Apple's notary service.
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$OPTIONS" \
  -exportPath "$OUT" -allowProvisioningUpdates | grep -v "Progress"

# Apple usually answers within a few minutes; allow up to forty.
echo "Waiting for Apple to notarize..."
for attempt in {1..80}; do
  if xcodebuild -exportNotarizedApp -archivePath "$ARCHIVE" -exportPath "$OUT" >"$OUT.log" 2>&1; then
    break
  fi
  if grep -q "No Accounts" "$OUT.log"; then
    echo "Xcode's account cannot be read. Is the Mac's screen locked? Unlock it and run this again." >&2
    exit 1
  fi
  if (( attempt == 80 )); then
    cat "$OUT.log" >&2
    echo "Apple did not notarize the app." >&2
    exit 1
  fi
  sleep 30
done

SIGNED="$OUT/TalkSift.app"
codesign --verify --strict --deep "$SIGNED"
xcrun stapler validate "$SIGNED"
spctl --assess --type execute --verbose "$SIGNED"

Tools/make-dmg.sh "$SIGNED"

git tag "$TAG"
git push origin "$TAG"
gh release create "$TAG" "$DMG" --title "TalkSift $VERSION" --generate-notes
echo "Released $TAG"
