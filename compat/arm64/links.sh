#!/bin/bash
# links.sh OUT VERSION...: does each version's recovery have every library function that the boot test's guest programs take? With the programs as our patched boot test builds them (imports.json, from build-check.sh).
# Reads the recovery disk (plain, so up to macOS 14) from Apple's restore image or, where there is none, from the whole update.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) out=$(cd "$1" && pwd); shift
look() {
  local v=$1 d; d=$(mktemp -d)
  python3 "$here/recovery.py" "$out/all.json" "$v" "$d/recovery.dmg"
  7z l "$d/recovery.dmg" > "$d/list.txt" || true
  7z x -y -o"$d/cache" "$d/recovery.dmg" -r 'dyld_shared_cache_arm64e*' > "$d/7z.txt" || tail -5 "$d/7z.txt"
  find "$d/cache" -name 'dyld_shared_cache_*' -printf '%s %P\n'
  python3 "$here/links.py" check "$here/imports.json" "$d/cache" || true
  tail -4 "$d/list.txt"; rm -rf "$d"
}
jq --slurpfile r "$here/../recoveries.json" '. as $i | . + [$r[0].recoveries[] | select(.update and (.version | startswith("10.") | not)) | select(.build as $b | $i | all(.build != $b)) | {version, build, size: 0, url: .update}]' "$here/images.json" > "$out/all.json"
for v; do look "$v" > "$out/$v.txt" 2>&1 & done; wait
for v; do echo "== $v"; cat "$out/$v.txt"; done
