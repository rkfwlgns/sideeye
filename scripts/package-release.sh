#!/bin/bash
# Builds a Release build and packages it for a GitHub Release:
#   build/SideEye-<version>.dmg  (drag-to-Applications installer, for most people)
#   build/SideEye-<version>.zip  (same app, zipped)
#
# On a Mac with a "Developer ID Application" certificate in the keychain, the app and DMG are
# signed with it, notarized by Apple, and stapled, so they open with no Gatekeeper warning.
# Notarization uses a notarytool keychain profile (default "sideeye-notary"), created once with:
#   xcrun notarytool store-credentials sideeye-notary --apple-id <email> --team-id <TEAMID>
# Signing keys and notary credentials stay in the local keychain; nothing secret is read from files.
# Without a Developer ID certificate (CI, contributors), it falls back to ad hoc signing.
#
# Usage: bash scripts/package-release.sh          (Developer ID if available, else ad hoc)
#        AD_HOC=1 bash scripts/package-release.sh (force ad hoc)
set -euo pipefail
cd "$(dirname "$0")/.."

NOTARY_PROFILE=${NOTARY_PROFILE:-sideeye-notary}
IDENTITY=""
if [[ -z "${AD_HOC:-}" ]]; then
  IDENTITY=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1)
fi

xcodegen generate
if [[ -n "$IDENTITY" ]]; then
  TEAM=$(sed -n 's/.*(\([A-Z0-9]*\))$/\1/p' <<<"$IDENTITY")
  echo "Signing with: $IDENTITY"
  SIGN_ARGS=(CODE_SIGN_IDENTITY="$IDENTITY" DEVELOPMENT_TEAM="$TEAM" OTHER_CODE_SIGN_FLAGS="--timestamp" CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO)
else
  echo "No Developer ID certificate found: ad hoc signing (users will see an Open Anyway step)."
  SIGN_ARGS=()
fi
xcodebuild -project SideEye.xcodeproj -scheme SideEye -configuration Release \
  -derivedDataPath build/release ${SIGN_ARGS[@]+"${SIGN_ARGS[@]}"} build | tail -1

APP=build/release/Build/Products/Release/SideEye.app
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
codesign --verify --deep --strict "$APP"

# Sends a file to Apple's notary service, waits for the verdict, and staples the ticket to it.
notarize() {
  xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait
}

if [[ -n "$IDENTITY" ]]; then
  SUBMIT=$(mktemp -d)/SideEye.zip
  ditto -c -k --keepParent "$APP" "$SUBMIT"
  notarize "$SUBMIT"
  xcrun stapler staple "$APP"
fi

# Zip
ZIP=build/SideEye-$VERSION.zip
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

# DMG: the app next to an Applications shortcut, so installing is one drag.
DMG=build/SideEye-$VERSION.dmg
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "SideEye" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
if [[ -n "$IDENTITY" ]]; then
  codesign --sign "$IDENTITY" --timestamp "$DMG"
  notarize "$DMG"
  xcrun stapler staple "$DMG"
  spctl -a -vv -t exec "$APP"
  spctl -a -vv -t open --context context:primary-signature "$DMG"
else
  codesign --sign - "$DMG"
fi
hdiutil verify "$DMG" >/dev/null

shasum -a 256 "$DMG" "$ZIP"
