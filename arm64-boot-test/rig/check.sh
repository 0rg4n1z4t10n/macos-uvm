#!/bin/bash
# Checks the loader on a hosted Mac: fetch the parts, place them, start the kernel under emulation.
# Apple's files stay in ~/Library/Caches and $WORK on this machine.
# rig/runs (rig/runs.arm64 on an Apple silicon Mac) holds one run per line: a name, the number of CPUs, then boot arguments. rig/ask.NAME, else rig/ask, holds what is asked in the guest. A word gfx:NAME=VALUE,... sets the graphics card up.
set -uo pipefail
cd "$(dirname "$0")/.."
[ -f rig/runs.$(uname -m) ] && cp rig/runs.$(uname -m) rig/runs
command -v go > /dev/null || PATH=$PATH:$(ls -d "$RUNNER_TOOL_CACHE"/go/*/*/bin | sort -V | tail -1)
T=$PWD/build/uvm-boot-test WORK=${WORK:-/tmp/uvm-rig}
rm -rf "$WORK"; mkdir -p "$WORK"
"$T" fetch > "$WORK/fetch.txt" 2>&1 || {
  url=$(curl -fsS https://mesu.apple.com/assets/macos/com_apple_macOSIPSW/com_apple_macOSIPSW.xml |
    grep -o 'https://updates[^<]*\.ipsw' | sort -u | tail -1)
  "$T" fetch "$url" > "$WORK/fetch.txt" 2>&1 || { cat "$WORK/fetch.txt"; exit 1; }; }
tail -1 "$WORK/fetch.txt"
. ../vmm/hv/src/modern/devices.sh
clang -dynamiclib -O1 "${device_flags[@]}" -o "$WORK/devices.dylib" src/aes.c src/decode.c src/ask.c "${devices[@]}" $([ "$(uname -m)" = arm64 ] && echo gfx/gfx.m -fobjc-arc -framework AppKit -framework IOSurface -framework Metal -framework ParavirtualizedGraphics) || exit 1
layer() {
  local at="$WORK/$2/layer-$1"; rm -rf "$at" "$at".*; mkdir -p "$at/bin" "$WORK/$2/src"
  printf '{"order": %s, "path": ["bin"]}\n' "$1" > "$at/uvm-layer.json"
  printf '#!/bin/sh\necho script of layer %s\n' "$1" > "$at/bin/script-$1"; chmod +x "$at/bin/script-$1"
  printf '#include <stdio.h>\nint main(void) { puts("program of layer %s"); }\n' "$1" > "$WORK/$2/src/p.c"
  clang -arch arm64 -mmacosx-version-min=15.0 -o "$at/bin/program-$1" "$WORK/$2/src/p.c"
  clang -arch arm64 -mmacosx-version-min=15.0 -fobjc-arc -o "$at/bin/hello" window/hello.m -framework AppKit -framework QuartzCore
  cp build/helpers/uvm-{window,where,draw,remote} "$at/bin/"
  printf 'volume\tlayer-%s\nowner\troot\ntree\t%s\t/\tall\n' "$1" "$at" > "$at.txt"; build/helpers/hostfs image "$at.txt" "$at.cdr"
  echo "disk $at.cdr" >> "$WORK/$2/layout.txt"
}
run() { mkdir -p "$WORK/$1"; "$T" place "$WORK/$1" "$2" "$3" > "$WORK/$1/out.txt" 2>&1 &&
  { [[ "$3" != *uvm.layers=* ]] || n=${3##*uvm.layers=}; n=${n:-0}; n=${n%% *}; [[ "$3" == *+safari* ]] && n=$((n - 3)); for i in $(seq $((n))); do layer "$i" "$1"; done; } >> "$WORK/$1/out.txt" 2>&1 &&
  UVM_GFX=$(grep -o 'gfx:[^ ]*' <<< "$3" | cut -d: -f2) OS_ACTIVITY_DT_MODE=enable python3 rig/gdbrun.py "$WORK/$1" "${SECONDS_EACH:-100}" >> "$WORK/$1/out.txt" 2>&1; }


[ -s rig/list ] && { echo "== stored sizes"; "$T" list | grep -E -f rig/list; }
grep -q "+own\|+base" rig/runs && { guest/build.sh build/helpers && cp build/uvm-base-key build/helpers/ || exit; }
grep -q "+own" rig/runs && "$T" prepare "$PWD/build/helpers/uvm-init"
grep -q "+base" rig/runs && { time "$T" prepare-base "$PWD/build/helpers" | grep -v progress; ls -la ~/Library/Caches/macos-uvm-boot-test; }
grep -q "+safari" rig/runs && { df -h /; time "$T" prepare-safari "$PWD/build/helpers" | grep -v progress; ls -la ~/Library/Caches/macos-uvm-boot-test; df -h /; }
[ "$(uname -m)" = arm64 ] && { echo "== drawing on this Mac itself"; cp build/helpers/uvm-draw "$WORK/draw"; codesign -s - -f "$WORK/draw" 2> /dev/null; "$WORK/draw" metal shader; }
[ "$(uname -m)" = arm64 ] && { echo "== the host's side of windows"; clang -fobjc-arc -Wall -I../vmm/hv/src/modern -o "$WORK/host" test/test_host.m window/host.m src/stamp.c -framework AppKit -framework QuartzCore -framework IOSurface -lcompression && "$WORK/host"; }
[ -s rig/look ] && { echo "== look"; bash rig/look; }
grep -q "+net" rig/runs && { mkdir -p build/net; guest/gvproxy.sh build/net build/net/licences; export PATH=$PATH:$PWD/build/net; }
[ -s rig/probe ] && [ "$(uname -m)" = arm64 ] && { echo "== graphics framework"
  grep -rn -i "featurelevel\|taskSize\|largeTask" "$(xcrun --show-sdk-path)/System/Library/Frameworks/ParavirtualizedGraphics.framework/Headers" | cut -c1-200
  grep -rhoE "(PGMemoryMap|PGGuest)[A-Za-z_]*|- *\(.*addRange.*;|(memoryMap|usingIOSurface)[A-Za-z]*;" "$(xcrun --show-sdk-path)/System/Library/Frameworks/ParavirtualizedGraphics.framework/Headers" | sort | uniq -c
  clang -fobjc-arc -Wall -o build/gfx-levels gfx/levels.m -framework Foundation -framework Metal -framework ParavirtualizedGraphics && OS_ACTIVITY_DT_MODE=enable build/gfx-levels
  for right in extended-virtual-addressing increased-memory-limit; do
    printf '<plist version="1.0"><dict><key>com.apple.developer.kernel.%s</key><true/></dict></plist>' $right > "$WORK/right.plist"
    codesign -s - -f --entitlements "$WORK/right.plist" build/gfx-levels 2> /dev/null; echo "-- with $right"; build/gfx-levels short
  done
  clang -fobjc-arc -Wall -o build/gfx-probe gfx/probe.m -framework Foundation -framework Metal -framework ParavirtualizedGraphics && build/gfx-probe; }
names=()
while read -r name cpus args; do
  [ -z "$name" ] && continue
  names+=("$name"); { run "$name" "$cpus" "$args" < /dev/null; echo "[$name ended]" >> "$WORK/$name/out.txt"; } &
  python3 rig/follow.py "$name" "$WORK/$name/out.txt" &
  ((${#names[@]} % 2 == 0)) && wait
done < rig/runs
wait
first=${names[0]:-}; [ -s rig/addresses ] && { echo "== names"; python3 rig/names.py "$WORK/$first" < rig/addresses; }
[ -s rig/find ] && { echo "== functions"; grep -E -f rig/find "$WORK/$first/symbols.txt" | sort -u | cut -c1-160 | head -150; }
for n in ${names[@]+"${names[@]}"}; do [ -s "$WORK/$n/picture.png" ] && { echo "== picture of $n"; python3 rig/picture.py "$WORK/$n/picture.png"; rm "$WORK/$n/picture.png"; }; done
[ -s rig/probe ] && for n in arm-io/gfx arm-io/iosurface-mapper; do echo "== $n"; "$T" tree "$n"; done
