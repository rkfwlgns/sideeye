#!/bin/bash
# Builds an ad hoc–signed Release build and zips it for a GitHub Release.
# Usage: scripts/package-release.sh            -> build/SideEye-<version>.zip
set -euo pipefail
cd "$(dirname "$0")/.."

xcodegen generate
xcodebuild -project SideEye.xcodeproj -scheme SideEye -configuration Release \
  -derivedDataPath build/release build | tail -1

APP=build/release/Build/Products/Release/SideEye.app
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
ZIP=build/SideEye-$VERSION.zip

codesign --verify --deep --strict "$APP"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
shasum -a 256 "$ZIP"
echo "$ZIP"
