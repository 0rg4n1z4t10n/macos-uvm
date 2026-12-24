#!/bin/bash
# In the VM, beside a running iPhone: which of iOS's services fail, what the crash reporter does, and whether Xcode's helper service is there.
S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl
export HOME=/var/root
to() { local p w; "${@:2}" & p=$!; (sleep "$1"; kill -9 $p) 2> /dev/null & w=$!; wait $p 2> /dev/null; kill $w 2> /dev/null; }
id=$(ls /uvm/root/Library/Developer/CoreSimulator/Devices | grep -E '^[0-9A-F-]{36}$' | while read -r d; do pgrep -f "launchd_sim.*$d" > /dev/null && echo "$d"; done | head -1)
echo "device $id"; for _ in 1 2 3 4 5 6; do ps axo pid,ppid,etime,command | grep -E '\([a-zA-Z]+\)$|<defunct>' | head -5; sleep 1; done
echo "== iOS jobs that ended badly"; to 90 $S spawn "$id" launchctl list > /tmp/simlist; awk '$2 != 0 && $2 != "-"' /tmp/simlist | head -40; wc -l < /tmp/simlist
echo "== Xcode's helper"; grep -iE "instruments|testmanager|DTService" /tmp/simlist; ps axo pid,command | grep -E "DTServiceHub|testmanagerd|CoreSimulatorBridge" | grep -v grep | cut -c1-250
for l in com.apple.pairedsyncd com.apple.testmanagerd; do to 60 $S spawn "$id" launchctl print "system/$l" | grep -E "state|runs|exit|program =|reason|signal" | head -12; done
to 60 $S spawn "$id" launchctl print system | grep -iE "instruments|testmanagerd|lockdown" | head
echo "== crash reporter"; launchctl print system/com.apple.ReportCrash | grep -E "state|runs|exit|program"
p=$(pgrep -x ReportCrash | head -1); to 30 sample "$p" 2 -file /tmp/rc.txt > /dev/null 2>&1; grep -E "^ +[+!: |]*[0-9]+ " /tmp/rc.txt 2> /dev/null | head -45 | cut -c1-190
which sample log lsof dtruss 2> /dev/null
to 60 log show --last 2m --style compact --predicate 'process == "ReportCrash" OR process == "launchd_sim"' 2>&1 | cut -c1-300 | tail -40
tail -40 /var/log/system.log 2> /dev/null | cut -c1-250
ls -lt /var/root/Library/Logs/* /Library/Logs/DiagnosticReports /uvm/root/Library/Developer/CoreSimulator/Devices/$id/data/Library/Logs/* 2> /dev/null | head -40
