#now
# The iPhone's start, and who logs most.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
g -t 25 'grep -vE "^ *$" /tmp/bs.txt | cut -c1-140 | uniq | tail -3; cut -c1-150 /tmp/profile.txt | tail -10'
u -t 60 'S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl; $S spawn booted log show --last 10s --style compact > /uvm/tmp/last.log 2>&1; wc -l < /uvm/tmp/last.log; awk "{p=\$4; sub(/\[.*/,\"\",p); c[p]++} END {for (k in c) print c[k], k}" /uvm/tmp/last.log | sort -rn | head -8; grep "failed lookup" /uvm/tmp/last.log | sed "s/.*failed lookup: //" | cut -c1-90 | sort | uniq -c | sort -rn | head -6'
