#!/bin/bash
# reach.sh OUT "VERSION..." LIBRARY FUNCTION [DEPTH]: reach.py for each version's recovery, and what WebKit's rules for its page helper say about TEXT, if $TEXT is set.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) out=$(cd "$1" && pwd) versions=$2; shift 2
look() {
  local v=$1 d; d=$(mktemp -d); shift
  python3 "$here/recovery.py" "$out/all.json" "$v" "$d/recovery.dmg" > /dev/null
  7z x -y -o"$d/cache" "$d/recovery.dmg" -r 'dyld_shared_cache_arm64e*' '*.sb' > "$d/7z.txt" || tail -5 "$d/7z.txt"
  python3 "$here/reach.py" "$d/cache" "$@"
  [ -z "${TEXT:-}" ] || find "$d/cache" -path '*WebKit.framework*' -name '*Web*.sb' | while read -r f; do echo "# $(basename "$f")"; grep -n -B3 -A1 -E "$TEXT" "$f" | cut -c1-160 || true; done
  rm -rf "$d"
}
jq --slurpfile r "$here/../recoveries.json" '. + [$r[0].recoveries[] | select(.update and (.version | startswith("10.") | not)) | {version, build, size: 0, url: .update}]' "$here/images.json" > "$out/all.json"
for v in $versions; do look "$v" "$@" > "$out/reach-$v.txt" 2>&1 & done
wait
for v in $versions; do echo "== $v"; cat "$out/reach-$v.txt"; done
