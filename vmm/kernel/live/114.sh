# Processor count, with the cheaper timer and messages on. Three rounds.
cd "$OUT"; K="$GITHUB_WORKSPACE/vmm/kernel"; T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"; "$K/kc.sh" put vm/uvmrec.cdr kc/apple.kc > /dev/null
echo "ROW tag                  fw kernel   pid1   init  shell (s from VMM start, host clock)"
for v in a b c; do for c in 4 2 1; do
  "$T" cpu$c-$v PID1=1 FB=0 NET=1 VSOCK=1 SMC=1 VMM_FLAGS="-W -x" UVM_VMM_TSC_DEADLINE=1 CPUS=$c
done; done 2>&1 | grep --line-buffered -v "Terminated\|sleep 0.05\|vsock.py\|^done"
