#now
# 710 again with more time: SpringBoard's and backboardd's stacks, one second each.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"; VM=layervm
g -t 240 'for n in SpringBoard backboardd; do p=$(ps axo pid,command | grep -E "/$n( |\$)" | grep -v grep | head -1 | awk "{print \$1}"); (sample $p 1 -mayDie -file /tmp/$n.txt > /tmp/$n.err 2>&1) & done; wait; for n in SpringBoard backboardd; do echo "== $n"; tail -2 /tmp/$n.err; sed -n "/Call graph/,/Total number/p" /tmp/$n.txt | sed -E "s/ load address.*//; s/\+ [0-9,]+ +\[0x[0-9a-f,x]+\]//" | grep -vE "wqthread|workq_kern" | cut -c1-170 | head -110; done'
