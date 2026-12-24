#!/bin/bash
# Checks the loader on a hosted Mac: fetch the parts, place them, start the kernel under emulation.
# Apple's files stay in ~/Library/Caches and $WORK on this machine.
# rig/runs holds one run per line: a name, then boot arguments. Two run at a time, because this runner has three cores.
set -uo pipefail
cd "$(dirname "$0")/.."
T=build/uvm-boot-test WORK=${WORK:-/tmp/uvm-rig}
rm -rf "$WORK"; mkdir -p "$WORK"
"$T" fetch > "$WORK/fetch.txt" 2>&1 || {
  url=$(curl -fsS https://mesu.apple.com/assets/macos/com_apple_macOSIPSW/com_apple_macOSIPSW.xml |
    grep -o 'https://updates[^<]*\.ipsw' | sort -u | tail -1)
  "$T" fetch "$url" > "$WORK/fetch.txt" 2>&1 || { cat "$WORK/fetch.txt"; exit 1; }; }
tail -1 "$WORK/fetch.txt"
qemu-system-aarch64 --version | head -1; qemu-system-aarch64 -M help | grep -i vmapple
dd if=/dev/zero of="$WORK/zero" bs=1024 count=64 2> /dev/null
{ echo "info mtree -f"; sleep 3; echo quit; } | qemu-system-aarch64 -M vmapple,accel=tcg -cpu max,pauth-impdef=on,sve=off,sme=off -m 4G -bios "$WORK/zero" \
  -display none -serial none -S -monitor stdio 2>&1 | head -60
run() { mkdir -p "$WORK/$1"; "$T" place "$WORK/$1" "$2" > "$WORK/$1/out.txt" 2>&1 &&
  python3 rig/gdbrun.py "$WORK/$1" "${SECONDS_EACH:-100}" >> "$WORK/$1/out.txt" 2>&1; }
names=()
while read -r name args; do
  [ -z "$name" ] && continue
  names+=("$name"); run "$name" "$args" < /dev/null &
  ((${#names[@]} % 2 == 0)) && wait
done < rig/runs
wait
for n in "${names[@]}"; do echo "== $n"; cat "$WORK/$n/out.txt"; done
