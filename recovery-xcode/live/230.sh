#now
cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }
vmsh -t 60 - <<'S'
export HOME=/var/root; S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl
tail -3 /tmp/bs.txt; uptime
ps axo pid,ppid,stat,%cpu,time,rss,command | grep -E "SpringBoard|backboardd|SimRender|diagnosticd" | grep -v grep | sed -E "s#/uvm/runtime.*RuntimeRoot#RT#" | cut -c1-150
$S spawn booted launchctl print system/com.apple.SpringBoard | grep -vE "^\s*$|=>|\"" | head -45
$S spawn booted log stream --level debug --style compact --predicate 'process == "SpringBoard" OR process == "launchd_sim"' > /tmp/sb.txt 2>&1 & p=$!; sleep 12; kill -9 $p; wc -l /tmp/sb.txt; cut -c12-300 /tmp/sb.txt | tail -30
S
