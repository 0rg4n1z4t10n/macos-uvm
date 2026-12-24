#!/bin/bash
# Checks the loader on a hosted Mac: fetch the parts, place them, start the kernel under emulation.
# Apple's files stay in ~/Library/Caches and $WORK on this machine.
set -uo pipefail
cd "$(dirname "$0")/.."
T=build/uvm-boot-test WORK=${WORK:-/tmp/uvm-rig}
mkdir -p "$WORK"
sysctl -n machdep.cpu.brand_string kern.osproductversion hw.memsize kern.hv_support
"$T" fetch || {
  url=$(curl -fsS https://mesu.apple.com/assets/macos/com_apple_macOSIPSW/com_apple_macOSIPSW.xml |
    grep -o 'https://updates[^<]*\.ipsw' | sort -u | tail -1)
  echo "fallback $url"; "$T" fetch "$url" || exit 1; }
ls -l ~/Library/Caches/macos-uvm-boot-test
for f in kernel ramdisk devicetree trustcache; do
  echo "$f: $(file -b ~/Library/Caches/macos-uvm-boot-test/$f.raw | cut -c1-160)"; done
echo "== place"
# Two runs at a time: this runner has three cores.
run() { mkdir -p "$WORK/$1"; "$T" place "$WORK/$1" "$2" > "$WORK/$1/out.txt" 2>&1 &&
  python3 rig/gdbrun.py "$WORK/$1" "${SECONDS_EACH:-100}" >> "$WORK/$1/out.txt" 2>&1; }
run plain "" & run iokit "io=0x1c kextlog=0x7" & wait
for n in plain iokit; do echo "== $n"; cat "$WORK/$n/out.txt"; done
