#!/bin/bash
# diskload.sh ROUNDS: the disk work our sessions do before any VM starts, and nothing of ours:
# mount the Recovery volume, copy BaseSystem.dmg off it, convert it, copy it again.
# Half the rounds run with Spotlight off. Each line says what is about to happen,
# so the last one in the log names what a lost Mac was doing.
set -uo pipefail
say() { echo "$(date -u +%T) $* | $(memory_pressure -Q | tail -1 | grep -o '[0-9]*%') free, load $(sysctl -n vm.loadavg), $(pgrep mds_stores | wc -l | tr -d " ") indexers, $(df -g / | awk 'END {print $4}') GB disk"; sync; sleep 5; }
dir=$(mktemp -d "$PWD/load.XXXX"); cd "$dir" || exit 1
dev=$(diskutil list | awk '/Recovery/ {print $NF; exit}')
for i in $(seq "${1:-4}"); do
  if ((i % 2)); then sudo mdutil -a -i on > /dev/null 2>&1; s=on; else sudo mdutil -a -i off > /dev/null 2>&1; s=off; fi
  say "round $i, Spotlight $s: mount"
  sudo diskutil mount "$dev" > /dev/null; mp=$(diskutil info "$dev" | awk -F': *' '/Mount Point/ {print $2}')
  src=$(sudo find "$mp" -maxdepth 3 -name BaseSystem.dmg | head -1)
  say "round $i: copy $(basename "$src")"
  sudo cp "$src" B.dmg && sudo chown "$USER" B.dmg
  say "round $i: convert"
  hdiutil convert -quiet B.dmg -format UDTO -o B
  say "round $i: four copies at once"
  for k in 1 2 3 4; do cat B.cdr > "C$k" & done; wait
  say "round $i: clean up"
  sudo diskutil unmount "$dev" > /dev/null; rm -f B.dmg B.cdr C?
done
sudo mdutil -a -i on > /dev/null 2>&1
say "all rounds done"
