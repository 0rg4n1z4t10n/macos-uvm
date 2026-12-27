#!/bin/bash
# user.sh OUT PROGRAM REGEX VERSION...: what a program of macOS's own does, in each version's recovery (user.py). PROGRAM is its path there.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) out=$(cd "$1" && pwd) program=$2 want=$3; shift 3
look() {
  local d; d=$(mktemp -d)
  python3 "$here/recovery.py" "$out/all.json" "$1" "$d/recovery.dmg"
  7z x -y -tdmg -o"$d/parts" "$d/recovery.dmg" > /dev/null
  rm "$d/recovery.dmg"
  7z x -y -tapfs -o"$d/files" "$(find "$d/parts" -name '*.apfs' -size +100M | head -1)" -r "${program##*/}" > /dev/null 2>&1 || true
  python3 "$here/user.py" "$(find "$d/files" -type f -path "*/$program" | head -1)" "$want"
  if [ "$program" = sbin/launchd ]; then python3 "$here/boottasks.py" "$(find "$d/files" -type f -path "*/$program" | head -1)"; fi
  rm -rf "$d"
}
jq --slurpfile r "$here/../recoveries.json" '. + [$r[0].recoveries[] | select(.update and (.version | startswith("10.") | not)) | {version, build, size: 0, url: .update}]' "$here/images.json" > "$out/all.json"
i=0
for v in "$@"; do
  look "$v" > "$out/user-$v.txt" 2>&1 &
  i=$((i + 1)); [ $((i % 3)) -ne 0 ] || wait
done
wait
for v in "$@"; do echo "== $v"; cat "$out/user-$v.txt"; done
