# kcboot with the kernel's own startup trace (kprintf needs debug=0x8).
cd "$OUT"
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
"$T" kcboot-trace PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W BOOT_TIMEOUT=40 KCBOOT=1 BOOT_ARGS="serial=3 debug=0x8 startup_debug=1"
grep -aE "kernel_bootstrap|kernel_startup|reached phase" serial-kcboot-trace.log | tail -40
tail -c 3000 serial-kcboot-trace.log
