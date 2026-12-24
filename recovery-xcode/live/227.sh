#now
cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }
vmsh -t 120 - <<'S'
export HOME=/var/root; S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl
$S bootstatus booted > /tmp/bs2.txt 2>&1 & p=$!; for i in $(seq 25); do kill -0 $p 2>/dev/null || break; sleep 1; done; tail -5 /tmp/bs2.txt; kill -9 $p 2>/dev/null
$S io booted screenshot /uvm/tmp/shot.png > /tmp/shot.txt 2>&1 & p=$!; for i in $(seq 40); do kill -0 $p 2>/dev/null || break; sleep 1; done; echo "screenshot after $i s"; kill -9 $p 2>/dev/null; cat /tmp/shot.txt; ls -la /uvm/tmp; uptime
S
