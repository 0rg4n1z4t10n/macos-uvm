#!/bin/sh
# Runs in the recovery, from the first MB of the disk that run.sh's agent_base makes; a program is at each of the next three.
part() { /bin/dd if=/s of="$2" bs=1048576 skip="$1" count=1 2> /dev/null && /bin/chmod 755 "$2"; }
trap 'echo UVM-BASE failed; /sbin/reboot -q' EXIT
set -ex
/bin/mkdir -p /usr/local/uvm
part 1 /usr/local/uvm/uvm-init
part 2 /usr/local/uvm/lookup
/bin/cp -p /sbin/launchd /sbin/launchd.apple
part 3 /sbin/launchd.new
/bin/mv -f /sbin/launchd.new /sbin/launchd
/bin/rm /s
/bin/sync
echo UVM-BASE made
trap - EXIT
/sbin/mount -ur / || true
/sbin/reboot -q
exit
