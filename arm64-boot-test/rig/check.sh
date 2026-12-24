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
echo "== tree"; "$T" tree | cut -c1-600
echo "== place"; "$T" place "$WORK" || exit 1
head -6 "$WORK/layout.txt"; echo "impdef: $(grep -c ^impdef "$WORK/layout.txt")"; grep ^site "$WORK/layout.txt" | wc -l
for cpu in ${CPUS:-"max,pauth-impdef=on,sve=off,sme=off"}; do
  echo "== boot with $cpu"
  python3 rig/gdbrun.py "$WORK" "${SECONDS_EACH:-300}" "$cpu"
done
