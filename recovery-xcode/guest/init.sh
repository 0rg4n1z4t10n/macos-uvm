#!/bin/sh
# Started by launchd in recovery: mount the Xcode disk on /uvm and start the
# agent that the host sends commands to.
exec > /dev/console 2>&1
echo "UVM-INIT up"
for dev in /dev/disk?s*; do
  [ "$(/System/Library/Filesystems/apfs.fs/Contents/Resources/apfs.util -p "$dev" 2>/dev/null)" = uvmdev ] || continue
  /sbin/mount_apfs -o noatime "$dev" /uvm && echo "UVM-INIT mounted $dev" && break
done
mkdir -p /uvm/tmp /uvm/root 2>/dev/null
/usr/local/uvm/uvm-agent --port 7070 &
i=0
while [ $i -lt 90 ]; do
  ip=$(/usr/sbin/ipconfig getifaddr en0) && break
  [ $i = 10 ] && /usr/sbin/ipconfig set en0 DHCP
  i=$((i + 1)); sleep 1
done
echo "UVM-READY ip=${ip:-none}"
wait
