#!/bin/bash
# In the VM, once when the Simulator's layer is made, as root after ready.sh: the iPhone's first start here, as the user runner.
# iOS registers all its apps and widgets by their full paths, so what it keeps from a start on the Mac is of no use here.
# It's up when bootstatus ends; SETTLE seconds later it's shut down, so that the widgets are drawn too. Unmounts the work
# disk at the end; the VM can only be stopped after that.
here=$(cd "$(dirname "$0")" && pwd) S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl
WAIT=${WAIT:-1500}; "$here/user.sh" "WAIT=$WAIT '$here/simboot.sh'" > /tmp/simboot.txt; grep -E "^boot" /tmp/simboot.txt
grep -q Finished /tmp/bs.txt || { cat /tmp/simboot.txt; exit 1; }
sleep "${SETTLE:-120}"
"$here/user.sh" "$S shutdown all"; killall CoreSimulatorService 2> /dev/null; sleep 2
w=$(cd -P /uvm && pwd) && cd / && rm -rf /uvm/tmp/* && sync && { umount "$w" || umount -f "$w"; }
