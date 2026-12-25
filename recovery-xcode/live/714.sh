#now
# Beside script 708: SpringBoard's threads by lldb.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"; VM=layervm
g -t 170 'export PATH=$PATH:/uvm/Xcode.app/Contents/Developer/usr/bin; tail -3 /tmp/bs.txt; for n in SpringBoard backboardd; do p=$(ps axo pid,command | grep -E "/$n( |\$)" | grep -v grep | head -1 | awk "{print \$1}"); (lldb --batch -p $p -o "bt all" -o detach > /tmp/$n.bt 2>&1) & done; wait; for n in SpringBoard backboardd; do echo "== $n"; grep -E "thread #|frame #" /tmp/$n.bt | sed -E "s/0x[0-9a-f]+ //" | cut -c1-150 | awk "/thread #/{n=0; t=\$0; next} {n++; if (n==1) f=\$0; if (f ~ /workq|mach_msg2_trap/ && n>1 && n<4 && f ~ /workq/) next; if (n<=22) {if (n==1) print t; print}}" | head -120; done'
