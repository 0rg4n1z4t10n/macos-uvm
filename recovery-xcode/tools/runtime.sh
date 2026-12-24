#!/bin/bash
# runtime.sh [copy]: put this Mac's ready-made shared cache of iOS 18.5 on the
# work disk; with "copy", also copy the runtime's disk to $OUT/runtime.raw.
cd "$OUT" || exit 1
C=/Library/Developer/CoreSimulator/Caches/dyld/$(sw_vers -buildVersion)
if [ "$1" = copy ]; then
  s=$("$(dirname "$0")/runtimedisk.sh")
  sudo dd if="${s/disk/rdisk}" of=runtime.raw bs=4m 2>&1 | tail -1; sudo chown "$(id -u)" runtime.raw; ls -la runtime.raw
fi
m=$(mktemp -d); d=$(hdiutil attach -nobrowse -owners on -mountpoint "$m" work.dmg | awk 'NR==1 {print $1}')
to=$m/Caches/dyld/$(sw_vers -buildVersion); mkdir -p "$to"
time ditto "$C"/*iOS-18-5.22F77 "$to/com.apple.CoreSimulator.SimRuntime.iOS-18-5.22F77"
df -h "$m" | tail -1; hdiutil detach "$d" > /dev/null
