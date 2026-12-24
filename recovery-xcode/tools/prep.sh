#!/bin/bash
# prep.sh: make root.raw, work.dmg (with the Simulator's cache and an iPhone),
# runtime.raw and xcode.dmg in $OUT, all from this Mac's own files.
T=$(cd "$(dirname "$0")" && pwd); cd "$OUT" || exit 1
( hdiutil create -quiet -size 10g -fs APFS -volname uvmdev -layout GPTSPUD -type UDIF work; du -m work.dmg ) &
xcrun simctl runtime list > /dev/null &
# vmnet picks its network itself, and this Mac is a VM on 192.168.64.0/24
sudo defaults write /Library/Preferences/SystemConfiguration/com.apple.vmnet Shared_Net_Address 192.168.77.1
sudo defaults write /Library/Preferences/SystemConfiguration/com.apple.vmnet Shared_Net_Mask 255.255.255.0
"$VMM/ci/get-basesystem.sh"
CACHE=host ADD=$T/../added.txt "$T/mkroot.sh" "$PWD/BaseSystem.cdr" "$PWD/root.raw" 2>&1
wait
( "$T/runtime.sh" > runtime.txt 2>&1; "$T/device.sh" > devicelog.txt 2>&1; "$T/putdevice.sh" >> devicelog.txt 2>&1 ) &
"$T/mkxcode.sh" "$PWD/xcode.dmg"; wait; cat runtime.txt devicelog.txt
