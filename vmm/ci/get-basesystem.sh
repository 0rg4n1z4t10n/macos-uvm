#!/bin/bash
# Put this Mac's recoveryOS image in ./BaseSystem.cdr (raw), from its Recovery
# volume (so the guest is macOS 15 on macos-15-intel and macOS 26 on
# macos-26-intel), or macOS 15's from Apple's recovery service if there is none.
# mkrecovery.sh can't use Apple's download yet: it is HFS+, without a Preboot volume.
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
  # Its signature check asks for the terminal's width, so it needs a terminal.
  FETCH=$OSXKVM/fetch-macOS-v2.py script -q /dev/null bash -c 'stty cols 80; exec python3 "$FETCH" -s sequoia -o "$PWD/rec"' > fetch.txt < /dev/null ||
    { tr '\r' '\n' < fetch.txt | tail -5; exit 1; }
  src=$PWD/rec/BaseSystem.dmg
fi
echo "recovery image: $src ($(sudo du -h "$src" | cut -f1))"
sudo cp "$src" BaseSystem.dmg && sudo chown "$USER" BaseSystem.dmg
[ -n "$dev" ] && sudo perl -e 'alarm shift; exec @ARGV' 60 diskutil unmount "$dev" >/dev/null 2>&1 || true
hdiutil convert -quiet BaseSystem.dmg -format UDTO -o BaseSystem
rm -f BaseSystem.dmg
