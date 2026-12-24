#now
cd "$OUT"; R=$GITHUB_WORKSPACE/recovery-xcode; T=$R/tools; g=$T/gsh.py
$g -t 290 - <<'S'
S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl
id=$($S list devices | grep uvm-iphone | grep -oE '[0-9A-F-]{36}'); echo $id; t0=$SECONDS
$S boot $id; echo "boot rc $? after $((SECONDS-t0)) s"
( $S bootstatus $id; date ) > /tmp/bs3.txt 2>&1 & p=$!
for i in $(seq 12); do echo "== $((SECONDS-t0)) s $(uptime | sed 's/.*averages://') mem $(sysctl -n kern.memorystatus_level) $(tail -4 /tmp/bs3.txt | tr -d '\n' | cut -c1-120)"; ps axo %cpu,time,rss,command | sort -nr | head -8 | sed -E 's#/uvm/runtime.*RuntimeRoot#RT#; s#/System/Volumes.*/#.../#' | cut -c1-90; kill -0 $p 2>/dev/null || break; sleep 15; done
S
