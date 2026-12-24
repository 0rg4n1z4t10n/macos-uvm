#now
cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }; pkill -f cmd-213.sh
vmsh -t 50 - <<'S'
export HOME=/var/root; S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl
$S spawn booted log stream --level debug --style compact > /tmp/ls.txt 2>&1 < /dev/null & p=$!; sleep 12; kill $p; kill -9 $p
wc -l /tmp/ls.txt; cut -c1-200 /tmp/ls.txt | awk '{print $4}' | sed 's/\[.*//' | sort | uniq -c | sort -nr | head -15
grep " lsd\[" /tmp/ls.txt | cut -c12-330 | tail -25
grep " launchd_sim\| apsd\[" /tmp/ls.txt | cut -c12-260 | tail -8
S
