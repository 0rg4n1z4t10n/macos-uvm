#now
# Beside script 708: what sample has written so far, and iOS's own log of SpringBoard's last errors.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"; VM=layervm
g -t 20 'ls -la /tmp/*.txt /tmp/*.err; ps axo etime,time,command | grep "[s]ample "; for n in SpringBoard backboardd; do tail -3 /tmp/$n.err; sed -n "/Call graph/,/Total number/p" /tmp/$n.txt | sed -E "s/ load address.*//; s/\+ [0-9,]+ +\[0x[0-9a-f,x]+\]//" | grep -vE "wqthread|workq_kern" | cut -c1-170 | head -110; done'
g -t 40 'S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl; id=$($S list devices | grep uvm-iphone | grep -oE "[0-9A-F-]{36}" | head -1); (sleep 25; kill $$) & $S spawn $id log show --last 2m --style compact --predicate "process == \"SpringBoard\" OR process == \"navd\"" 2>&1 | cut -c1-220 | tail -40'
