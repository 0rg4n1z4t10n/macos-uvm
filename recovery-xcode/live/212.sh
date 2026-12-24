#now
cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }
vmsh -t 30 - <<'S'
export HOME=/var/root; S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl
( $S bootstatus booted > /tmp/bs.txt 2>&1; date >> /tmp/bs.txt; $S io booted screenshot /uvm/tmp/shot.png > /tmp/shot.txt 2>&1; date >> /tmp/shot.txt ) < /dev/null > /dev/null 2>&1 &
S
for i in 1 2 3 4 5; do sleep 25; vmsh -t 20 'uptime; tail -4 /tmp/bs.txt; cat /tmp/shot.txt; ls -la /uvm/tmp; ps axo pid,%cpu,time,rss,command | grep -E "backboardd|SpringBoard|SimRender|SimMetal|diagnosticd|iagnostic" | grep -v grep | sed -E "s#/uvm/runtime.*RuntimeRoot#RT#" | cut -c1-200'; done
