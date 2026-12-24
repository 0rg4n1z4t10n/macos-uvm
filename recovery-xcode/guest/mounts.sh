#!/bin/bash
# In the VM, before launchd takes over: mount the two APFS disks, which uvm-init's disks can't read (it opens the
# volume itself, which APFS refuses): the work disk on /Volumes/uvmdev and the iOS runtime on /Volumes/ios.
for _ in 1 2 3 4 5 6 7 8 9 10; do
  for dev in /dev/disk*s*; do
    mount | grep -q "^$dev on " && continue
    mkdir -p /Volumes/.try; mount_apfs -o rdonly "$dev" /Volumes/.try 2> /dev/null || continue
    to=; [ -f /Volumes/.try/.uvm-work ] && to=uvmdev; [ -d /Volumes/.try/Library/Developer/CoreSimulator/Profiles/Runtimes ] && to=ios
    umount /Volumes/.try
    [ $to ] && mkdir -p /Volumes/$to && mount_apfs -o noatime$([ $to = ios ] && echo ,rdonly) "$dev" /Volumes/$to
  done
  [ -f /Volumes/uvmdev/.uvm-work ] && [ -d /Volumes/ios/Library ] && exit 0
  sleep 1
done
echo "a disk is missing"; ls /dev/disk*; mount; exit 1
