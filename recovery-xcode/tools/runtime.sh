#!/bin/bash
# runtime.sh: copy this Mac's iOS 18.5 runtime to $OUT/runtime.raw and its
# ready-made shared cache onto the work disk. Over NFS a VM reads both, but
# every file lookup costs a 2 ms round trip.
cd "$OUT" || exit 1
C=/Library/Developer/CoreSimulator/Caches/dyld/$(sw_vers -buildVersion)
for _ in $(seq 90); do mount | grep -q "Volumes/iOS_22F77" && break; sleep 2; done
v=$(mount | awk '/Volumes\/iOS_22F77/ {print $1}')
s=$(diskutil info "$v" | awk '/APFS Physical Store:/ {print $NF}' | sed 's/s[0-9]*$//')
sudo dd if="/dev/r$s" of=runtime.raw bs=4m 2>&1 | tail -1 & p=$!
m=$(mktemp -d); d=$(hdiutil attach -nobrowse -owners on -mountpoint "$m" work.dmg | awk 'NR==1 {print $1}')
to=$m/Caches/dyld/$(sw_vers -buildVersion); mkdir -p "$to"
time ditto "$C"/*iOS-18-5.22F77 "$to/com.apple.CoreSimulator.SimRuntime.iOS-18-5.22F77"
df -h "$m" | tail -1; hdiutil detach "$d" > /dev/null
wait $p; sudo chown "$(id -u)" runtime.raw; ls -la runtime.raw
