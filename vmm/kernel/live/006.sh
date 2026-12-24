# Smaller kernel collections with Apple's own kernel: the kexts a normal boot loads, then the minimal set.
cd "$OUT"; cp vm/t0 prof/x2dl.t0; . ./kdkroot.txt; export KDKROOT
K="$GITHUB_WORKSPACE/vmm/kernel"; T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
base=(PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W)
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
awk '{print $1}' log/loaded.txt | grep '^com\.apple' | grep -v '^com\.apple\.kpi\.' > kc/loaded.txt; wc -l kc/loaded.txt kc/minimal.txt
for s in loaded minimal; do
  "$K/mkkc.sh" "$KDKROOT/System/Library/Kernels/kernel" kc/$s.txt kc/$s.kc > log/mkkc-$s.txt 2>&1 || { echo "== $s: no collection"; grep -i -E "error|could not|missing|not found|undefined" log/mkkc-$s.txt | head -30; tail -5 log/mkkc-$s.txt; continue; }
  python3 "$K/kcinfo.py" kc/$s.kc --kdk "$KDKROOT" --names > log/kc-$s.txt; head -16 log/kc-$s.txt
done
echo "ROW tag                  fw kernel   pid1   init  shell (s from VMM start, host clock)"
for s in loaded minimal; do
  [ -f kc/$s.kc ] || continue
  "$K/kc.sh" put vm/uvmrec.cdr kc/$s.kc
  BOOT_TIMEOUT=120 "$T" kc-$s "${base[@]}"
  grep -q "UVM-SHELL ready" vm/serial.log || { grep -a -n "panic\|Waiting\|Still waiting" vm/serial.log | head; tail -25 vm/serial.log | cut -c1-180; }
done
