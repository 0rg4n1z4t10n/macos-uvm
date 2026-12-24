#!/bin/bash
# Installed as /sbin/launchd by mkrecovery.sh with PID1=1: runs as process 1 in
# place of launchd, so nothing but our init and the commands it starts runs.
exec < /dev/console > /dev/console 2>&1
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
echo "UVM-PID1 up $(sysctl -n kern.boottime)"
d=/System/Volumes/Data
mount_tmpfs -s 268435456 "$d" || mount -t tmpfs tmpfs "$d"
mkdir -p "$d/private/var/tmp" "$d/private/var/run" "$d/private/var/db" "$d/private/tmp"
chmod 1777 "$d/private/tmp" "$d/private/var/tmp"
cp -Rp /System/Library/Templates/Data/private/etc "$d/private/"
cp -Rp /System/Library/Templates/Data/private/var/select "$d/private/var/" 2>/dev/null
echo "UVM-PID1 data ready"
while :; do
  /bin/bash /usr/local/uvm/init.sh
  rmdir /tmp/uvm-init.lock 2>/dev/null
  sleep 1
done
