#!/bin/bash
# In the VM, once when the Simulator's layer is made: the iPhone's first start here, so that iOS's app database has the paths of
# the VM and not the Mac's. Unmounts the work disk at the end; the VM can only be stopped after that.
here=$(cd "$(dirname "$0")" && pwd) S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl
: "${HOME:=/var/root}"; export HOME
WAIT=${WAIT:-1200} "$here/simboot.sh" > /tmp/simboot.txt; grep -E "^boot" /tmp/simboot.txt
grep -q Finished /tmp/bs.txt || { cat /tmp/simboot.txt; exit 1; }
"$S" shutdown all; killall CoreSimulatorService 2> /dev/null; sleep 2
w=$(cd -P /uvm && pwd) && cd / && rm -rf /uvm/tmp/* && sync && { umount "$w" || umount -f "$w"; }
