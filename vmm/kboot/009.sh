# kcboot with uvm-vmm's own SMC (OpenCore injected VirtualSMC before).
:
cd "$OUT"
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
base=(PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W BOOT_TIMEOUT=120)
"$T" kcboot-a "${base[@]}" KCBOOT=1
grep -a kcboot vm/vmm.err; cat vm/boot-uuid; head -40 vm/serial.log | cut -c1-160; echo ...; tail -25 vm/serial.log | cut -c1-160
