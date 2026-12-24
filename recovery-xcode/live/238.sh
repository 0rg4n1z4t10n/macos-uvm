cd "$OUT"; R=$GITHUB_WORKSPACE/recovery-xcode; T=$R/tools; g=$T/gsh.py
$g -t 280 - <<'S'
S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl
( $S bootstatus booted; date ) > /tmp/bs3.txt 2>&1 & p=$!
for i in $(seq 12); do echo "== $(date +%T) $(uptime | sed 's/.*averages://') mem $(sysctl -n kern.memorystatus_level) $(tail -4 /tmp/bs3.txt | tr -d '\n' | cut -c1-120)"; ps axo %cpu,time,rss,command | sort -nr | head -7 | sed -E 's#/uvm/runtime.*RuntimeRoot#RT#; s#/System/Volumes.*/#.../#' | cut -c1-90; kill -0 $p 2>/dev/null || break; sleep 18; done
S
