cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }; T=$GITHUB_WORKSPACE/recovery-xcode/tools
vmsh -t 80 - <<'S'
export HOME=/var/root; S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl
$S bootstatus booted > /tmp/bs2.txt 2>&1 & p=$!; for i in $(seq 40); do kill -0 $p 2>/dev/null || break; sleep 1; done; date; tail -4 /tmp/bs2.txt; kill -9 $p 2>/dev/null
$S io booted screenshot /uvm/tmp/shot.png 2>&1 | tail -1; uptime
S
$T/get.sh /uvm/tmp/shot.png log/shot3.png
