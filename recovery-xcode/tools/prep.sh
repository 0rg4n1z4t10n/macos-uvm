#!/bin/bash
# prep.sh: make root.raw and work.dmg in $OUT, and share this Mac's Xcode, iOS
# 18.5 runtime and Simulator caches over NFS for VMs.
T=$(cd "$(dirname "$0")" && pwd); cd "$OUT" || exit 1
runtime=/Library/Developer/CoreSimulator/Volumes/iOS_22F77
( hdiutil create -quiet -size 10g -fs APFS -volname uvmdev -layout GPTSPUD -type UDIF work; du -m work.dmg ) &
( mount | grep -q "$runtime" || xcrun simctl runtime list > /dev/null
  for _ in $(seq 90); do mount | grep -q "$runtime" && break; sleep 2; done
  "$T/share.sh" "$(realpath /Applications/Xcode_16.4.app)" "$runtime" /System/Volumes/Data/Library/Developer/CoreSimulator/Caches ) > share.txt 2>&1 &
# vmnet picks its network itself, and this Mac is a VM on 192.168.64.0/24
sudo defaults write /Library/Preferences/SystemConfiguration/com.apple.vmnet Shared_Net_Address 192.168.77.1
sudo defaults write /Library/Preferences/SystemConfiguration/com.apple.vmnet Shared_Net_Mask 255.255.255.0
"$VMM/ci/get-basesystem.sh"
CACHE=host ADD=$T/../added.txt "$T/mkroot.sh" "$PWD/BaseSystem.cdr" "$PWD/root.raw" 2>&1
wait; cat share.txt; "$T/runtime.sh"
