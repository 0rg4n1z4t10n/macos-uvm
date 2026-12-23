#!/bin/bash
# mkxcode.sh OUT.raw [SIZE]: a disk with this runner's own Xcode, Simulator
# framework and one iOS runtime, for the VM to mount on /uvm.
# RUNTIME=18.5 picks the runtime; empty leaves runtimes out.
set -euo pipefail
out=$1 SIZE=${2:-70g} RUNTIME=${RUNTIME-18.5}
xcode=$(readlink -f "${XCODE:-/Applications/Xcode.app}")
t0=$SECONDS; lap() { echo "mkxcode: $1 at $((SECONDS - t0)) s"; }
rm -f "$out"; mkfile -n "$SIZE" "$out"
disk=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage "$out" | awk 'NR==1 {print $1}')
diskutil eraseDisk APFSX uvmdev GPT "$disk" > /dev/null
d=/Volumes/uvmdev; sudo diskutil enableOwnership "$d" > /dev/null; sudo mdutil -i off "$d" > /dev/null 2>&1 || true
skip=(); for p in ${SKIP_PLATFORMS-AppleTVOS AppleTVSimulator WatchOS WatchSimulator XROS XRSimulator DriverKit}; do skip+=(--exclude "/Contents/Developer/Platforms/$p.platform/Developer/SDKs"); done
sudo mkdir -p "$d/Xcode.app" "$d/Library/Developer/CoreSimulator/Profiles/Runtimes" "$d/root/Library/Developer" "$d/tmp"
sudo rsync -aE "${skip[@]}" "$xcode/" "$d/Xcode.app/"
lap "Xcode copied ($(sudo du -sh "$d/Xcode.app" | cut -f1))"
for p in PrivateFrameworks CommandLineTools; do [ -d "/Library/Developer/$p" ] && [ "$p" != CommandLineTools ] && sudo rsync -aE "/Library/Developer/$p" "$d/Library/Developer/"; done
for p in Profiles/DeviceTypes; do [ -d "/Library/Developer/CoreSimulator/$p" ] && sudo rsync -aE "/Library/Developer/CoreSimulator/$p" "$d/Library/Developer/CoreSimulator/Profiles/"; done
lap "CoreSimulator copied"
if [ -n "$RUNTIME" ]; then
  r=$(find /Library/Developer/CoreSimulator/Volumes -maxdepth 7 -name "iOS $RUNTIME.simruntime" 2>/dev/null | head -1)
  [ -n "$r" ] && sudo rsync -aE "$r" "$d/Library/Developer/CoreSimulator/Profiles/Runtimes/" && lap "runtime copied ($(sudo du -sh "$r" | cut -f1))" || echo "runtime $RUNTIME not found"
fi
df -h "$d" | tail -1
hdiutil detach "$disk" > /dev/null || hdiutil detach -force "$disk" > /dev/null
lap "disk written"
