#now
# 130 and 133 ended up running at the same time (a #now script made the session forget the one it interrupted): stop both, then run everything in turn.
pkill -f 'cmd-13[0-3].sh'; pkill -f 'fwtrial.sh|/trial.sh|vm-up.sh'; sleep 2; "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"; ps -axo pid,command | grep -c "[u]vm-vmm-core"
rm -rf vm; for n in 141 143 144 145 146 147 148; do f=$GITHUB_WORKSPACE/vmm/live/$n.sh; [ -f "$f" ] && { echo "=== $n"; bash "$f" > "log/$n.txt" 2>&1; }; done
