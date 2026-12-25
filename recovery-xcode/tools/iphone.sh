#!/bin/bash
# iphone.sh: $OUT/work.dmg, the VM's writable disk, with the test app and an iPhone Simulator that has had iOS's
# long first start on this Mac, without the iOS services in ios-off.txt.
set -uo pipefail
T=$(cd "$(dirname "$0")" && pwd); cd "$OUT" || exit 1
id=$(xcrun simctl create uvm-iphone com.apple.CoreSimulator.SimDeviceType.iPhone-16 com.apple.CoreSimulator.SimRuntime.iOS-18-5) || exit 1
t=$SECONDS; xcrun simctl boot "$id"; xcrun simctl bootstatus "$id" > device.txt 2>&1
echo "first start on this Mac: $((SECONDS - t)) s"; tail -1 device.txt
again() { xcrun simctl shutdown "$id"; local t=$SECONDS; xcrun simctl boot "$id"; xcrun simctl bootstatus "$id" > /dev/null 2>&1; echo "start again on this Mac, $1: $((SECONDS - t)) s"; }
again "all services"
xcrun simctl spawn "$id" launchctl list | awk 'NR > 1 {print $3}' | sort > ios-jobs.txt
grep -E -f "$T/ios-off.txt" ios-jobs.txt | grep -vE 'testmanager|instruments|application|UIKitApplication' > ios-off.txt
while read -r l; do xcrun simctl spawn "$id" launchctl disable "user/foreground/$l" 2>&1; done < ios-off.txt | sort | uniq -c | head -3
echo "$(wc -l < ios-off.txt) of iOS's $(wc -l < ios-jobs.txt) services switched off"; cp ios-jobs.txt ios-off.txt "$OUT/log/" 2> /dev/null
again "without them"
xcrun simctl spawn "$id" launchctl list | wc -l; xcrun simctl shutdown "$id"
rm -f work.dmg; hdiutil create -quiet -size "${SIZE:-16g}" -fs APFS -volname uvmdev -layout GPTSPUD -type UDIF work || exit 1
m=$(mktemp -d); d=$(hdiutil attach -nobrowse -owners on -mountpoint "$m" work.dmg | awk 'NR==1 {print $1}')
to=$m/root/Library/Developer/CoreSimulator/Devices
sudo mkdir -p "$to" "$m/tmp" "$m/work"; sudo touch "$m/.uvm-work"
sudo ditto ~/Library/Developer/CoreSimulator/Devices/"$id" "$to/$id"
sudo cp ~/Library/Developer/CoreSimulator/Devices/device_set.plist "$to/"
sudo cp ios-off.txt "$m/"; sudo ditto "$T/../app" "$m/app"; sudo chown -R 0:0 "$m"
sudo du -sm "$to" "$m/app"; hdiutil detach "$d" > /dev/null || hdiutil detach -force "$d" > /dev/null
