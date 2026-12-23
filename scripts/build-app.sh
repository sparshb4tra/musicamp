#!/bin/bash
# Builds build/Musicamp.app: compiles, bundles the default skin and icon, and signs it.
#
#   MUSICAMP_UNIVERSAL=1          build for Apple silicon and Intel (the release does this)
#   MUSICAMP_SIGN_IDENTITY=name   sign with that identity; "-" signs ad hoc
#
# Without MUSICAMP_SIGN_IDENTITY it signs with your Apple Development or Developer ID identity when there
# is one, so macOS keeps the Music and audio permissions across rebuilds; otherwise ad hoc.
set -euo pipefail
cd "$(dirname "$0")/.."

APP=build/Musicamp.app
CACHE=build/cache
BASE_SKIN_MD5=5e4f10275dcb1fb211d4a8b4f1bda236   # base-2.91.wsz in the Winamp Skin Museum

if [ "${MUSICAMP_UNIVERSAL:-0}" = 1 ]; then
  swift build -c release --arch arm64 --arch x86_64
  BIN=.build/apple/Products/Release/Musicamp
else
  swift build -c release
  BIN=.build/release/Musicamp
fi

mkdir -p "$CACHE"
if [ ! -s "$CACHE/base-2.91.wsz" ]; then
  echo "Fetching the default skin from the Winamp Skin Museum..."
  curl -fsSL "https://r2.webampskins.org/skins/$BASE_SKIN_MD5.wsz" -o "$CACHE/base-2.91.wsz.tmp"
  [ "$(md5 -q "$CACHE/base-2.91.wsz.tmp")" = "$BASE_SKIN_MD5" ] || { echo "default skin checksum mismatch" >&2; exit 1; }
  mv "$CACHE/base-2.91.wsz.tmp" "$CACHE/base-2.91.wsz"
fi
if [ ! -s "$CACHE/AppIcon.icns" ]; then
  rm -rf "$CACHE/AppIcon.iconset"
  swift scripts/make-icon.swift "$CACHE/AppIcon.iconset"
  iconutil -c icns "$CACHE/AppIcon.iconset" -o "$CACHE/AppIcon.icns"
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Musicamp"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp "$CACHE/base-2.91.wsz" "$CACHE/AppIcon.icns" "$APP/Contents/Resources/"
cp Resources/museum-skins.tsv LICENSE THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/"

# The first Apple Development or Developer ID identity, by its SHA-1 so two certificates with the same name
# (after a renewal) can't make it ambiguous.
FOUND=$({ security find-identity -v -p codesigning 2>/dev/null || true; } | awk '/Apple Development|Developer ID Application/ {print; exit}')
IDENTITY="${MUSICAMP_SIGN_IDENTITY:-$(awk '{print $2}' <<< "$FOUND")}"
IDENTITY="${IDENTITY:--}"
NAME="${MUSICAMP_SIGN_IDENTITY:-$(awk -F'"' '{print $2}' <<< "$FOUND")}"
codesign --force --sign "$IDENTITY" "$APP"
codesign --verify --strict "$APP"
echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/Musicamp"), signed $([ "$IDENTITY" = - ] && echo "ad hoc" || echo "by $NAME"))"
