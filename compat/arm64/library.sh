#!/bin/bash
# library.sh OUT "VERSION..." LIBRARY REGEX [NAME...]: functions of a library in each version's recovery (library.py). LIBRARY may be several, with commas.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) out=$(cd "$1" && pwd) versions=$2 libraries=$3 want=$4; shift 4
look() {
  local v=$1 d; d=$(mktemp -d); shift
  python3 "$here/recovery.py" "$out/all.json" "$v" "$d/recovery.dmg"
  7z x -y -o"$d/cache" "$d/recovery.dmg" -r 'dyld_shared_cache_arm64e*' > "$d/7z.txt" || tail -5 "$d/7z.txt"
  for l in ${libraries//,/ }; do python3 "$here/library.py" "$d/cache" "$l" "$want" "$@"; done
  rm -rf "$d"
}
jq --slurpfile r "$here/../recoveries.json" '. + [$r[0].recoveries[] | select(.update and (.version | startswith("10.") | not)) | {version, build, size: 0, url: .update}]' "$here/images.json" > "$out/all.json"
i=0
for v in $versions; do
  look "$v" "$@" > "$out/library-$v.txt" 2>&1 &
  i=$((i + 1)); [ $((i % 3)) -ne 0 ] || wait
done
wait
for v in $versions; do echo "== $v"; cat "$out/library-$v.txt"; done
