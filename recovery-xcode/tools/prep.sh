#!/bin/bash
# prep.sh: make root.raw, work.dmg (with the Simulator's cache and an iPhone)
# and xcode.dmg in $OUT, all from this Mac's own files. One step at a time: a
# fresh runner's disk is slow, and copies at the same time starve each other.
T=$(cd "$(dirname "$0")" && pwd); cd "$OUT" || exit 1
t0=$SECONDS; lap() { echo "prep: $1 at $((SECONDS - t0)) s"; }
# vmnet picks its network itself, and this Mac is a VM on 192.168.64.0/24
sudo defaults write /Library/Preferences/SystemConfiguration/com.apple.vmnet Shared_Net_Address 192.168.77.1
sudo defaults write /Library/Preferences/SystemConfiguration/com.apple.vmnet Shared_Net_Mask 255.255.255.0
"$VMM/ci/get-basesystem.sh"
CACHE=host ADD=$T/../added.txt "$T/mkroot.sh" "$PWD/BaseSystem.cdr" "$PWD/root.raw" 2>&1; lap "recovery root"
hdiutil create -quiet -size 10g -fs APFS -volname uvmdev -layout GPTSPUD -type UDIF work; lap "work disk"
"$T/runtime.sh"; lap "Simulator cache"
"$T/mkxcode.sh" "$PWD/xcode.dmg"; lap "Xcode"
"$T/device.sh"; "$T/putdevice.sh"; lap "iPhone"
