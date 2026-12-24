#!/bin/bash
# iphone.sh: $OUT/work.dmg, the VM's writable disk, with the test app and an iPhone Simulator that has had iOS's
# long first start on this Mac.
set -uo pipefail
T=$(cd "$(dirname "$0")" && pwd); cd "$OUT" || exit 1
id=$(xcrun simctl create uvm-iphone com.apple.CoreSimulator.SimDeviceType.iPhone-16 com.apple.CoreSimulator.SimRuntime.iOS-18-5) || exit 1
t=$SECONDS; xcrun simctl boot "$id"; xcrun simctl bootstatus "$id" > device.txt 2>&1
echo "first start on this Mac: $((SECONDS - t)) s"; tail -1 device.txt
xcrun simctl shutdown "$id"
rm -f work.dmg; hdiutil create -quiet -size "${SIZE:-16g}" -fs APFS -volname uvmdev -layout GPTSPUD -type UDIF work || exit 1
m=$(mktemp -d); d=$(hdiutil attach -nobrowse -owners on -mountpoint "$m" work.dmg | awk 'NR==1 {print $1}')
to=$m/root/Library/Developer/CoreSimulator/Devices
sudo mkdir -p "$to" "$m/tmp" "$m/work"; sudo touch "$m/.uvm-work"
sudo ditto ~/Library/Developer/CoreSimulator/Devices/"$id" "$to/$id"
sudo ditto "$T/../app" "$m/app"; sudo chown -R 0:0 "$m"
sudo du -sm "$to" "$m/app"; hdiutil detach "$d" > /dev/null || hdiutil detach -force "$d" > /dev/null
