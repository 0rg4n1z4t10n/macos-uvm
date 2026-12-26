# kcboot with startup_debug=1: which bootstrap step it stops at.
cd "$OUT"
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
base=(PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W BOOT_TIMEOUT=45 UVM_VMM_TRACE=30 BOOT_ARGS="serial=3 startup_debug=1")
"$T" kcboot-c "${base[@]}" KCBOOT=1
grep -a "kernel_bootstrap" vm/serial.log | tail -8; tail -3 vm/serial.log | cut -c1-150
grep -a -v "^$" vm/vmm.err | tail -12 | cut -c1-220
rips=$(grep -a -o "rip[= ]*0x[0-9a-f]*" vm/vmm.err | tail -8 | grep -o "0x[0-9a-f]*" | sort -u)
python3 "$GITHUB_WORKSPACE/vmm/tools/kcsym.py" vm/boot.kc $rips
