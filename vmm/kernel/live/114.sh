# Collections with Apple's own kernel: the original, the minimal set and a leaner one. Three rounds.
cd "$OUT"; . ./kdkroot.txt; export KDKROOT
K="$GITHUB_WORKSPACE/vmm/kernel"; T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
python3 "$K/kcset.py" "$KDKROOT" "$K/sets/lean.txt" --out kc/lean.txt
"$K/mkkc.sh" "$KDKROOT/System/Library/Kernels/kernel" kc/lean.txt kc/lean.kc > log/mkkc-lean.txt 2>&1 || { grep -i -E "error|could not|missing|not found|undefined" log/mkkc-lean.txt | head -30; tail -5 log/mkkc-lean.txt; }
ls -la kc/*.kc
echo "ROW tag                  fw kernel   pid1   init  shell (s from VMM start, host clock)"
for v in a b c; do for s in apple minimal lean; do
  [ -f kc/$s.kc ] || continue
  "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"; "$K/kc.sh" put vm/uvmrec.cdr kc/$s.kc > /dev/null
  BOOT_TIMEOUT=90 "$T" set-$s-$v PID1=1 FB=0 NET=1 VSOCK=1 SMC=1 VMM_FLAGS=-W
done; done 2>&1 | grep --line-buffered -v "Terminated\|sleep 0.05\|vsock.py\|^done"
