# Our own XNU: a collection with it and the smallest kext set that booted, on the current path (OpenCore, boot.efi).
cd "$OUT"; . ./kdkroot.txt; export KDKROOT
K="$GITHUB_WORKSPACE/vmm/kernel"; T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
base=(PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W)
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
kernel=xnu-work/variants/stock/obj-lto0/RELEASE_X86_64/kernel; [ -f "$kernel" ] || { echo "no kernel"; exit 1; }
for set in loaded minimal; do
  "$K/mkkc.sh" "$kernel" kc/$set.txt kc/own-$set.kc > log/mkkc-own-$set.txt 2>&1 && break
  echo "== $set: no collection"; grep -i -E "error|could not|missing|not found|undefined" log/mkkc-own-$set.txt | cut -c1-240 | head -30; tail -5 log/mkkc-own-$set.txt | cut -c1-600
done
[ -f kc/own-$set.kc ] || exit 1
python3 "$K/kcinfo.py" kc/own-$set.kc | head -16
"$K/kc.sh" put vm/uvmrec.cdr kc/own-$set.kc
echo "ROW tag                  fw kernel   pid1   init  shell (s from VMM start, host clock)"
BOOT_TIMEOUT=120 "$T" own-$set "${base[@]}" BOOT_ARGS="serial=3 -unsafe_kernel_text"
grep -a "Darwin Kernel Version" vm/serial.log
grep -q "UVM-SHELL ready" vm/serial.log && "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" 'uname -a; sysctl kern.version' || { grep -a -n "panic\|Waiting" vm/serial.log | head; tail -40 vm/serial.log | cut -c1-180; }
