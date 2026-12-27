#!/bin/bash
# kind.sh IMAGES VERSION...: which kind of release each version's recovery says it is, and the names in the file that says so.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) images=$1; shift
for v in "$@"; do
  d=$(mktemp -d)
  python3 "$here/recovery.py" "$images" "$v" "$d/recovery.dmg" > /dev/null
  7z x -y -tdmg -o"$d/parts" "$d/recovery.dmg" > /dev/null
  rm "$d/recovery.dmg"
  7z x -y -tapfs -o"$d/files" "$(find "$d/parts" -name '*.apfs' -size +100M | head -1)" -r SystemVersion.plist > /dev/null 2>&1 || true
  echo "== $v"
  find "$d/files" -name SystemVersion.plist -exec python3 -c 'import plistlib, sys; p = plistlib.load(open(sys.argv[1], "rb")); print(sorted(p), p.get("ReleaseType"))' {} \;
  rm -rf "$d"
done
