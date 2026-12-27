#!/bin/bash
# flags.sh OUT VERSION...: how the files that the first program needs are marked in each version's recovery (inodes.py).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) out=$(cd "$1" && pwd); shift
look() {
  local v=$1 d; d=$(mktemp -d)
  python3 "$here/recovery.py" "$out/all.json" "$v" "$d/recovery.dmg"
  7z x -y -tdmg -o"$d/parts" "$d/recovery.dmg" > /dev/null
  rm "$d/recovery.dmg"
  python3 "$here/inodes.py" "$(find "$d/parts" -name '*.apfs' -size +100M | head -1)" dyld_shared_cache_arm64e dyld_shared_cache_arm64e.01 launchd dyld mount bash sh libSystem.B.dylib launchd.plist SystemVersion.plist WindowServer
  rm -rf "$d"
}
jq --slurpfile r "$here/../recoveries.json" '. + [$r[0].recoveries[] | select(.update and (.version | startswith("10.") | not)) | {version, build, size: 0, url: .update}]' "$here/images.json" > "$out/all.json"
i=0
for v; do look "$v" > "$out/$v.txt" 2>&1 & ((++i % 3)) || wait; done; wait
for v; do echo "== $v"; cat "$out/$v.txt"; done
