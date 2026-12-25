#now
# Beside script 708: what lldb has found.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"; VM=layervm
for i in 1 2 3 4 5 6; do g -t 25 'ls -la /tmp/*.bt; pgrep -l lldb; grep -c "frame #" /tmp/*.bt' && break; sleep 8; done
g -t 50 'for n in backboardd SpringBoard; do echo "== $n"; grep -E "thread #|frame #" /tmp/$n.bt | sed -E "s/0x[0-9a-f]+ //g" | cut -c1-150 | awk "/thread #/{t=\$0; n=0; skip=0; next} {n++; if (n==1) {f=\$0} else if (n==2) {skip=(f \$0 ~ /workq|start_wqthread/); if (!skip) {print t; print f; print}} else if (!skip && n<24) print}" | head -110; done'
