#!/bin/bash
# app-files.sh TOOL ZIG --missing LIST | --have LIST: after fetch.sh, on a Mac or Linux with python3: the app out of its disk image or archive into
# TOOL/files/app.tar, with stand-ins for the frameworks that it links and the base lacks (stubs.py).
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
tool=$1 zig=$2 how=$3 list=$4
files=$here/$tool/files work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
mkdir "$work/in" "$work/out"
for f in "$files"/*; do
  case $f in
    *.dmg) if [ "$(uname)" = Darwin ]; then
        mkdir "$work/mnt"; { yes 2> /dev/null || true; } | hdiutil attach -quiet -nobrowse -readonly -noverify -mountpoint "$work/mnt" "$f" > /dev/null
        cp -R "$work"/mnt/*.app "$work/in/"; hdiutil detach -quiet "$work/mnt"
      else "$here/tools/unpack.sh" "$f" "$work/in"; fi ;;
    *) "$here/tools/unpack.sh" "$f" "$work/in" ;;
  esac
  rm "$f"
done
app=$(find "$work/in" -maxdepth 3 -name '*.app' -prune | head -1)
[ -n "$app" ] || { echo "$tool: no app in the download" >&2; exit 1; }
mv "$app" "$work/out/$(basename "$app" | tr -d ' ')"
python3 -I "$here/tools/stubs.py" "$how" "$list" --arch "${ARCH:-x86_64}" --zig "$zig" "$work/out/stubs" "$work"/out/*.app
tar -C "$work/out" -cf "$files/app.tar" .
