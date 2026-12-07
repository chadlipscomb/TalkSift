#!/bin/zsh
# Publishes the version in VERSION: builds, signs, notarizes, and attaches the
# disk image to a GitHub release, which is where installed copies look for
# updates.
#
# Needs, once per Mac:
#   1. A "Developer ID Application" certificate in the keychain
#      (Xcode > Settings > Accounts > Manage Certificates > +).
#   2. Notary credentials saved under a profile name:
#        xcrun notarytool store-credentials talksift-notary
#      (asks for the Apple ID, team ID and an app-specific password).
#      Set NOTARY_PROFILE to use another name.
#   3. The GitHub CLI, signed in: gh auth login
set -euo pipefail
cd "$(dirname "$0")"

VERSION="$(tr -d '[:space:]' < VERSION)"
TAG="v$VERSION"
PROFILE="${NOTARY_PROFILE:-talksift-notary}"
APP=build/TalkSift.app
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
if ! codesign -dvv "$APP" 2>&1 | grep -q "^Authority=Developer ID Application:"; then
  echo "No Developer ID certificate: a release must be signed with one (see the top of this file)." >&2
  exit 1
fi

Tools/make-dmg.sh
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"
spctl --assess --type open --context context:primary-signature --verbose "$DMG"

git tag "$TAG"
git push origin "$TAG"
gh release create "$TAG" "$DMG" --title "TalkSift $VERSION" --generate-notes
echo "Released $TAG"
