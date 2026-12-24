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
clang -dynamiclib -O1 -Ipci -o "$WORK/devices.dylib" src/aes.c src/decode.c src/ask.c pci/*.c || exit 1
run() { mkdir -p "$WORK/$1"; "$T" place "$WORK/$1" "$2" "$3" > "$WORK/$1/out.txt" 2>&1 &&
  python3 rig/gdbrun.py "$WORK/$1" "${SECONDS_EACH:-100}" >> "$WORK/$1/out.txt" 2>&1; }


grep -q "+own\|+base" rig/runs && { guest/build.sh build/helpers && cp build/uvm-base-key build/helpers/ || exit; }
grep -q "+own" rig/runs && "$T" prepare "$PWD/build/helpers/uvm-init"
grep -q "+base" rig/runs && { time "$T" prepare-base "$PWD/build/helpers" | grep -v progress; ls -la ~/Library/Caches/macos-uvm-boot-test; }
grep -q "+net" rig/runs && { command -v gvproxy > /dev/null || GOBIN=/usr/local/bin go install github.com/containers/gvisor-tap-vsock/cmd/gvproxy@v0.9.1; }
names=()
while read -r name cpus args; do
  [ -z "$name" ] && continue
  names+=("$name"); run "$name" "$cpus" "$args" < /dev/null &
  ((${#names[@]} % 2 == 0)) && wait
done < rig/runs
wait
for n in "${names[@]}"; do echo "== $n"; cat "$WORK/$n/out.txt"; done
first=${names[0]}; [ -s rig/addresses ] && { echo "== names"; python3 rig/names.py "$WORK/$first" < rig/addresses; }
