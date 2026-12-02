#!/bin/bash
# Builds an ad hoc-signed Release build and packages it for a GitHub Release:
#   build/SideEye-<version>.dmg  (drag-to-Applications installer, for most people)
#   build/SideEye-<version>.zip  (same app, zipped)
# Usage: bash scripts/package-release.sh
set -euo pipefail
cd "$(dirname "$0")/.."

xcodegen generate
xcodebuild -project SideEye.xcodeproj -scheme SideEye -configuration Release \
  -derivedDataPath build/release build | tail -1

APP=build/release/Build/Products/Release/SideEye.app
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
codesign --verify --deep --strict "$APP"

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
codesign --sign - "$DMG"
hdiutil verify "$DMG" >/dev/null

shasum -a 256 "$DMG" "$ZIP"
