#!/bin/bash
# In the VM, beside a hanging test: where Xcode, its helpers and the app are.
for n in DTServiceHub xcodebuild testmanagerd lsdiagnose Probe; do
  for p in $(pgrep -x $n); do
    echo "=== $n $p: $(ps -o etime=,time=,command= -p "$p" | cut -c1-200)"
    sample "$p" 1 -file /tmp/s.$p > /dev/null 2>&1 & w=$!; for _ in $(seq 40); do kill -0 $w 2> /dev/null || break; sleep 1; done; kill -9 $w 2> /dev/null
    sed -n '/^Call graph/,/^Total number/p' /tmp/s.$p | sed -E 's/ load address.*//; s/\+ [0-9]+ +\[0x[0-9a-f]+\]//' | cut -c1-170 | head -"${L:-70}"
  done
done
tail -5 /uvm/work/uitest.log | cut -c1-400
ls -t /var/root/Library/Logs/CoreSimulator/*/ | head; ls -d /uvm/work/dd/Logs/Test/*.xcresult/Staging 2> /dev/null
