#!/bin/bash
# Checks the loader on a hosted Mac: fetch the parts, place them, start the kernel under emulation.
# Apple's files stay in ~/Library/Caches and $WORK on this machine.
# rig/runs holds one run per line: a name, the number of CPUs, then boot arguments. Two run at a time, because this runner has three cores.
set -uo pipefail
cd "$(dirname "$0")/.."
T=$PWD/build/uvm-boot-test WORK=${WORK:-/tmp/uvm-rig}
rm -rf "$WORK"; mkdir -p "$WORK"
"$T" fetch > "$WORK/fetch.txt" 2>&1 || {
  url=$(curl -fsS https://mesu.apple.com/assets/macos/com_apple_macOSIPSW/com_apple_macOSIPSW.xml |
    grep -o 'https://updates[^<]*\.ipsw' | sort -u | tail -1)
  "$T" fetch "$url" > "$WORK/fetch.txt" 2>&1 || { cat "$WORK/fetch.txt"; exit 1; }; }
tail -1 "$WORK/fetch.txt"
"$T" report > "$WORK/report.txt" 2>&1; echo "== report on a Mac without a hypervisor"; cat "$WORK/report.txt"
clang -dynamiclib -O1 -o "$WORK/devices.dylib" src/aes.c src/decode.c || exit 1
run() { mkdir -p "$WORK/$1"; "$T" place "$WORK/$1" "$2" "$3" > "$WORK/$1/out.txt" 2>&1 &&
  python3 rig/gdbrun.py "$WORK/$1" "${SECONDS_EACH:-100}" >> "$WORK/$1/out.txt" 2>&1; }
"$T" tree arm-io/pcie; echo; "$T" tree arm-io/gic
rig/disk.sh ~/Library/Caches/macos-uvm-boot-test/ramdisk.raw 2>&1
if grep -q "+own" rig/runs; then
  guest=$(cat rig/guest); git fetch -q --depth 1 origin "$guest" && rm -rf "$WORK/guest" && mkdir "$WORK/guest" &&
    git -C "$(git rev-parse --show-toplevel)" archive "$guest" vmm/guest | tar x -C "$WORK/guest"
  make -s -C "$WORK/guest/vmm/guest" build/uvm-init-arm64 && "$T" prepare "$WORK/guest/vmm/guest/build/uvm-init-arm64"
  codesign -dvvv "$WORK/guest/vmm/guest/build/uvm-init-arm64" 2>&1 | grep -i cdhash=
fi
names=()
while read -r name cpus args; do
  [ -z "$name" ] && continue
  names+=("$name"); run "$name" "$cpus" "$args" < /dev/null &
  ((${#names[@]} % 2 == 0)) && wait
done < rig/runs
wait
for n in "${names[@]}"; do echo "== $n"; cat "$WORK/$n/out.txt"; done
first=${names[0]}; [ -s rig/addresses ] && { echo "== names"; python3 rig/names.py "$WORK/$first" < rig/addresses; }
