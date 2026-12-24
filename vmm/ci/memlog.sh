#!/bin/bash
# The host's memory every few seconds while a session runs: memlog.sh FILE [SECONDS]
# (free, inactive, file cache, wired and compressed MB, swap in use, the VMM's resident MB).
f=$1 every=${2:-3}
while :; do
  vm_stat | awk -v t="$(date -u +%T)" -v swap="$(sysctl -n vm.swapusage | awk '{print $6}')" \
    -v rss="$(ps -axo rss=,comm= | awk '/uvm-vmm-core/ {s += $1} END {printf "%d", s / 1024}')" '
    function mb(v) { sub(/\./, "", v); return int(v * 4096 / 1048576) }
    /Pages free/ {f = mb($3)} /Pages inactive/ {i = mb($3)} /Pages wired/ {w = mb($4)}
    /File-backed/ {c = mb($3)} /occupied by compressor/ {z = mb($5)}
    END {printf "%s free %5d inactive %5d files %5d wired %5d compressed %4d swap %s vmm %5d\n", t, f, i, c, w, z, swap, rss}' >> "$f"
  tail -n 1200 "$f" > "$f.new" && cat "$f.new" > "$f"; rm -f "$f.new"
  sleep "$every"
done
