#!/bin/bash
# Put this Mac's recoveryOS image in ./BaseSystem.cdr (raw), from its Recovery
# volume (so the guest is macOS 15 on macos-15-intel and macOS 26 on
# macos-26-intel), or macOS 15's from Apple's recovery service if there is none.
# mkrecovery.sh can't use Apple's download yet: it is HFS+, without a Preboot volume.
# BaseSystem.origin says whether Apple's signature on the image's chunklist was checked (chunklist.py, needs python3);
# with SECURE=1 a signature or chunk that doesn't match stops it.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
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
cl=${src%.dmg}.chunklist
if ! sudo test -f "$cl"; then
  echo "BaseSystem.dmg: Apple's signature not checked, no chunklist beside it" > BaseSystem.origin
elif ! python3 -c '' 2> /dev/null; then
  echo "BaseSystem.dmg: Apple's signature not checked, no python3" > BaseSystem.origin
elif sum=$(sudo cat "$cl" | python3 "$here/chunklist.py" BaseSystem.dmg /dev/stdin 2>&1); then
  echo "BaseSystem.dmg sha256 $sum, Apple's signature on its chunklist checked" > BaseSystem.origin
else
  echo "BaseSystem.dmg: Apple's signature check FAILED: $sum" > BaseSystem.origin
  [ "${SECURE:-}" = 1 ] && { cat BaseSystem.origin >&2; exit 1; }
fi
cat BaseSystem.origin
[ -n "$dev" ] && sudo perl -e 'alarm shift; exec @ARGV' 60 diskutil unmount "$dev" >/dev/null 2>&1 || true
hdiutil convert -quiet BaseSystem.dmg -format UDTO -o BaseSystem
rm -f BaseSystem.dmg
