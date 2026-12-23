#!/bin/bash
# Musicamp installer: downloads the latest release, installs it and opens it.
#
#   curl -fsSL https://raw.githubusercontent.com/sparshb4tra/musicamp/main/install.sh | bash
#
# The release isn't notarized. A browser marks what it downloads as quarantined and macOS then
# blocks the app until you allow it in System Settings; curl doesn't, and the flag is cleared
# below in case the app picked one up anyway.
set -euo pipefail

REPO="sparshb4tra/musicamp"
TMP="$(mktemp -d)"
MOUNT="$TMP/mount"
cleanup() {
  hdiutil detach -quiet "$MOUNT" 2>/dev/null || true
  rm -rf "$TMP"
}
trap cleanup EXIT

[ "$(uname -s)" = Darwin ] || { echo "Musicamp is a Mac app." >&2; exit 1; }
IFS=. read -r major minor _ <<< "$(sw_vers -productVersion).0"
if [ "$major" -lt 14 ] || { [ "$major" -eq 14 ] && [ "$minor" -lt 4 ]; }; then
  echo "Musicamp needs macOS 14.4 or later; this Mac has $(sw_vers -productVersion)." >&2
  exit 1
fi

DEST_DIR=/Applications
[ -w "$DEST_DIR" ] || { DEST_DIR="$HOME/Applications"; mkdir -p "$DEST_DIR"; }
DEST="$DEST_DIR/Musicamp.app"

echo "→ downloading the latest Musicamp release"
curl -fsSL "https://github.com/$REPO/releases/latest/download/Musicamp.dmg" -o "$TMP/Musicamp.dmg" || {
  echo "Download failed. Get it from https://github.com/$REPO/releases/latest" >&2
  exit 1
}

echo "→ installing to $DEST_DIR"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$MOUNT" "$TMP/Musicamp.dmg"
[ -d "$MOUNT/Musicamp.app" ] || { echo "Musicamp.app is missing from the disk image." >&2; exit 1; }
pkill -x Musicamp 2>/dev/null && sleep 1 || true
rm -rf "$DEST"
ditto "$MOUNT/Musicamp.app" "$DEST"
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true

echo "→ opening Musicamp"
open "$DEST"

cat <<'DONE'

Musicamp is installed.

macOS asks two things the first time:
  - to let Musicamp control Music: its buttons, sliders and track info need this
  - to let it record Music's audio: the visualiser and equalizer need this.
    Nothing is recorded or saved.

Right-click the player for skins, sizes and Pin in Place. Cmd-R picks a random skin.
DONE
