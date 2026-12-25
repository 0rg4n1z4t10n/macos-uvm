#!/bin/bash
# In the VM: shut the iPhone down, start it again, and say how long that took and what used the processor.
S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl
here=$(cd "$(dirname "$0")" && pwd)
export HOME=/var/root
id=$($S list devices | grep uvm-iphone | grep -oE '[0-9A-F-]{36}' | head -1)
$S shutdown "$id" 2> /dev/null; sleep 2
t=$SECONDS; $S boot "$id" || exit 1; $S bootstatus "$id" > /tmp/bs.txt 2>&1 & p=$!
"$here/profile.sh" $p > /tmp/profile.txt 2>&1 & wait $p
echo "started in $((SECONDS - t)) s: $(tail -1 /tmp/bs.txt)"; cat /tmp/profile.txt
ps axo time,%cpu,command | sort -r | head -8 | cut -c1-140
