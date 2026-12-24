#!/bin/bash
# Put this runner's macOS recoveryOS image in ./BaseSystem.cdr (raw), from the
# local Recovery volume, or from Apple's recovery service if there is none.
set -euo pipefail
[ -f BaseSystem.cdr ] && exit 0
dev=$(diskutil list | awk '/Recovery/ {print $NF; exit}')
src=""
sudo mdutil -a -i off >/dev/null 2>&1 || true
if [ -n "$dev" ] && sudo perl -e 'alarm shift; exec @ARGV' 60 diskutil mount -mountOptions nobrowse,rdonly "$dev" >/dev/null 2>&1; then
  mp=$(diskutil info "$dev" | awk -F': *' '/Mount Point/ {print $2}')
  src=$(sudo find "$mp" -maxdepth 3 -name BaseSystem.dmg | head -1)
fi
if [ -z "$src" ]; then
  echo "no local recovery image; fetching from Apple's recovery service"
  python3 "$OSXKVM/fetch-macOS-v2.py" -s sequoia -o "$PWD/rec" >/dev/null
  src=$PWD/rec/BaseSystem.dmg
fi
echo "recovery image: $src ($(sudo du -h "$src" | cut -f1))"
sudo cp "$src" BaseSystem.dmg && sudo chown "$USER" BaseSystem.dmg
[ -n "$dev" ] && sudo perl -e 'alarm shift; exec @ARGV' 60 diskutil unmount "$dev" >/dev/null 2>&1 || true
hdiutil convert -quiet BaseSystem.dmg -format UDTO -o BaseSystem
rm -f BaseSystem.dmg
