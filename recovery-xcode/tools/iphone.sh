#!/bin/bash
# iphone.sh: $OUT/work.dmg, the VM's writable disk, with the test app and an iPhone Simulator that has had iOS's
# long first start on this Mac. OFF=1: without the iOS services in ios-off.txt; in the VM its start then hangs.
# DEVICES: a new folder to make the iPhone in, in place of the user's own Simulators. WORK: the disk's name (uvmdev).
# MEASURE=1: also start it twice more, before and after switching those services off, and print the times.
set -uo pipefail
T=$(cd "$(dirname "$0")" && pwd); cd "$OUT" || exit 1
IOS_ID=${IOS_ID:-iOS-18-5} set=~/Library/Developer/CoreSimulator/Devices
[ -z "${DEVICES:-}" ] || { set=$DEVICES; mkdir -p "$set"; }
sim() { xcrun simctl ${DEVICES:+--set "$DEVICES"} "$@"; }
id=$(sim create uvm-iphone com.apple.CoreSimulator.SimDeviceType.iPhone-16 com.apple.CoreSimulator.SimRuntime.$IOS_ID) || exit 1
t=$SECONDS; sim boot "$id"; sim bootstatus "$id" > device.txt 2>&1
echo "first start on this Mac: $((SECONDS - t)) s"; tail -1 device.txt
again() { sim shutdown "$id"; local t=$SECONDS; sim boot "$id"; sim bootstatus "$id" > /dev/null 2>&1; echo "start again on this Mac, $1: $((SECONDS - t)) s"; }
[ -z "${MEASURE:-}" ] || again "all services"
sim spawn "$id" launchctl list | awk 'NR > 1 {print $3}' | sort > ios-jobs.txt
grep -E -f "$T/ios-off.txt" ios-jobs.txt | grep -vE 'testmanager|instruments|application|UIKitApplication' > ios-off.txt
[ -z "${OFF:-}" ] || while read -r l; do sim spawn "$id" launchctl disable "user/foreground/$l" 2>&1; done < ios-off.txt | sort | uniq -c | head -3
echo "$(wc -l < ios-off.txt) of iOS's $(wc -l < ios-jobs.txt) services${OFF:+ switched off} in ios-off.txt"; cp ios-jobs.txt ios-off.txt "$OUT/log/" 2> /dev/null
[ -z "${MEASURE:-}" ] || { again "without them"; sim spawn "$id" launchctl list | wc -l; }
sim shutdown "$id"
rm -f work.dmg; hdiutil create -quiet -size "${SIZE:-16g}" -fs APFS -volname "${WORK:-uvmdev}" -layout GPTSPUD -type UDIF work || exit 1
m=$(mktemp -d); d=$(hdiutil attach -nobrowse -owners on -mountpoint "$m" work.dmg | awk 'NR==1 {print $1}')
to=$m/root/Library/Developer/CoreSimulator/Devices
sudo mkdir -p "$to" "$m/tmp" "$m/work"; sudo touch "$m/.uvm-work"
sudo ditto "$set/$id" "$to/$id"
sudo cp "$set/device_set.plist" "$to/"
[ -z "${OFF:-}" ] || {
off=$(sudo find /private/var/tmp /private/tmp "${TMPDIR:-/tmp}" -path "*SimDevice.$id/disabled*.plist" 2> /dev/null | head -1)
[ -n "$off" ] && sudo cp "$off" "$m/disabled.plist" || echo "launchd_sim's list of switched-off services not found"
}
sudo cp ios-off.txt "$m/"; sudo ditto "$T/../app" "$m/app"; sudo chown -R 0:0 "$m"
sudo du -sm "$to" "$m/app"; hdiutil detach "$d" > /dev/null || hdiutil detach -force "$d" > /dev/null
