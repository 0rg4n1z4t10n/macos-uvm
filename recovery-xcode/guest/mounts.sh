#!/bin/bash
# In the VM, before launchd takes over: mount the two APFS disks, which uvm-init's disks can't read (it opens the
# volume itself, which APFS refuses): the work disk where /uvm leads and the iOS runtime on /Volumes/ios.
# uvm's own work disk is HFS+, and there already.
w=/$(ls -l /uvm | sed "s/.*-> //")
on() { mount | grep -qE " on (/System/Volumes/Data)?$1 "; }
for _ in 1 2 3 4 5 6 7 8 9 10; do
  for dev in /dev/disk*s*; do
    mount | grep -q "^$dev on " && continue
    mkdir -p /Volumes/.try; mount_apfs -o rdonly "$dev" /Volumes/.try 2> /dev/null || continue
    to=; [ -f /Volumes/.try/.uvm-work ] && to=${w##*/}; [ -d /Volumes/.try/Library/Developer/CoreSimulator/Profiles/Runtimes ] && to=ios
    umount /Volumes/.try
    [ $to ] && mkdir -p /Volumes/$to && mount_apfs -o noatime$([ $to = ios ] && echo ,rdonly) "$dev" /Volumes/$to
  done
  [ -f "$w/.uvm-work" ] || { on "$w" && touch "$w/.uvm-work"; }
  [ -f "$w/.uvm-work" ] && [ -d /Volumes/ios/Library ] && exit 0
  sleep 1
done
echo "a disk is missing"; ls /dev/disk*; mount; exit 1
