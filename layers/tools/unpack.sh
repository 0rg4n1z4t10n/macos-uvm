#!/bin/bash
# unpack.sh FILE DIR: on Linux, unpack an archive, disk image or installer package to read what's in it. Needs 7z.
set -uo pipefail
f=$1 d=$2; mkdir -p "$d"
case $f in
  *.dmg) 7z x -y -o"$d" "$f" > /dev/null 2>&1; find "$d" -maxdepth 3 \( -name '*.hfs' -o -name '*.apfs' \) | while read -r i; do 7z x -y -o"$d" "$i" > /dev/null 2>&1; rm -f "$i"; done ;;
  *.pkg) 7z x -y -o"$d" "$f" > /dev/null 2>&1; find "$d" -name 'Payload*' -type f | while read -r p; do mkdir -p "$p.d"; 7z x -y -so "$p" 2> /dev/null | (cd "$p.d" && cpio -idm --quiet 2> /dev/null) || 7z x -y -o"$p.d" "$p" > /dev/null; rm -f "$p"; done ;;
  *.zip|*.whl) unzip -qo "$f" -d "$d" ;;
  *) tar -xf "$f" -C "$d" ;;
esac
[ -n "$(ls -A "$d")" ] || { echo "nothing came out of $f" >&2; exit 1; }
