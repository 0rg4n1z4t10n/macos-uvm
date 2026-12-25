#now
# What the start still waits for, and how far the test is.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
u -t 60 'grep -v "^ *$" /tmp/bs2.txt | tail -2; tail -4 /uvm/work/test.log | cut -c1-200; S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl; $S spawn booted log show --last 20s --info --style compact > /uvm/tmp/l.log 2>&1; wc -l < /uvm/tmp/l.log; awk "{p=\$4; sub(/\[.*/,\"\",p); c[p]++} END {for (k in c) print c[k], k}" /uvm/tmp/l.log | sort -rn | head -8; grep "CoreSimulatorBridge" /uvm/tmp/l.log | grep -v "NSKeyed\|NSSecure\|allowed" | cut -c1-260 | tail -25; ps axo %cpu,time,command | sort -rn | head -6 | cut -c1-150'
