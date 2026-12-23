#!/bin/bash
# Builds build/Musicamp.dmg: a universal Musicamp.app, signed ad hoc (there's no Developer ID to
# notarize with; see "Signing" in the README), next to a link to Applications.
set -euo pipefail
cd "$(dirname "$0")/.."

MUSICAMP_UNIVERSAL=1 MUSICAMP_SIGN_IDENTITY=- scripts/build-app.sh

APP=build/Musicamp.app
DMG=build/Musicamp.dmg
STAGE=build/dmg
lipo "$APP/Contents/MacOS/Musicamp" -verify_arch arm64 x86_64
codesign --verify --deep --strict "$APP"

rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/Musicamp.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname Musicamp -srcfolder "$STAGE" -fs HFS+ -format UDZO "$DMG"
rm -rf "$STAGE"
hdiutil verify -quiet "$DMG"

VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
echo "Musicamp $VERSION: $DMG ($(du -h "$DMG" | cut -f1 | xargs))"
shasum -a 256 "$DMG"
