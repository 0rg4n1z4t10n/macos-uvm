# (again: 014 failed because trial.sh wrote into the VM folder before vm-up made it)
cd "$OUT"
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
base=(PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W BOOT_TIMEOUT=45 KCBOOT=1)
"$T" kcboot-d REBUILD=1 "${base[@]}"
tail -2 vm/serial.log | cut -c1-150
syms=$(python3 "$GITHUB_WORKSPACE/vmm/tools/kcsym.py" vm/boot.kc _startup_phase _max_cpus_initialized _machine_info _kernel_bootstrap_thread | tee /dev/stderr | grep " = " | awk '{print $3}')
peek=$(for a in $syms; do printf '%#x,' $((a - 0xffffff8000000000)); printf '%#x,' $((a - 0xffffff8000000000 + 8)); done)
echo "peek $peek"
"$T" kcboot-peek "${base[@]}" UVM_VMM_TRACE=20 UVM_VMM_PEEK="${peek%,}"
grep -a "peek" vm/vmm.err | tail -8
