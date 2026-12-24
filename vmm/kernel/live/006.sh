# Our own XNU: a collection with it and the smallest kext set that booted, on the current path (OpenCore, boot.efi).
cd "$OUT"; . ./kdkroot.txt; export KDKROOT
K="$GITHUB_WORKSPACE/vmm/kernel"; T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
base=(PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W)
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
kernel=$(sed -n 's/^KERNEL=\([^ ]*\).*/\1/p' kernel-path.txt); [ -f "$kernel" ] || { echo "no kernel"; exit 1; }
set=loaded
"$K/mkkc.sh" "$kernel" kc/$set.txt kc/own-$set.kc > log/mkkc-own.txt 2>&1 || { grep -i -E "error|could not|missing|not found|undefined" log/mkkc-own.txt | head -40; tail -5 log/mkkc-own.txt; exit 1; }
python3 "$K/kcinfo.py" kc/own-$set.kc | head -16
"$K/kc.sh" put vm/uvmrec.cdr kc/own-$set.kc
echo "ROW tag                  fw kernel   pid1   init  shell (s from VMM start, host clock)"
BOOT_TIMEOUT=120 "$T" own-$set "${base[@]}" BOOT_ARGS="serial=3 -unsafe_kernel_text"
grep -a "Darwin Kernel Version" vm/serial.log
grep -q "UVM-SHELL ready" vm/serial.log && "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" 'uname -a; sysctl kern.version' || { grep -a -n "panic\|Waiting" vm/serial.log | head; tail -40 vm/serial.log | cut -c1-180; }
