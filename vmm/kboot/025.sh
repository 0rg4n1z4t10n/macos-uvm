# kcboot stops in OSKextRemoveKextBootstrap, with free memory plentiful (024). It takes the kext lock first:
# see with kext logging whether a kext load is pending (one that would need user space) when it stops.
# REBUILD also takes in the clock fix (256-byte CMOS) from the kernel thread.
cd "$OUT"
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
"$T" kcboot-kext REBUILD=1 PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W BOOT_TIMEOUT=60 KCBOOT=1 BOOT_ARGS="serial=3 debug=0x8 startup_debug=1 kextlog=0xff4"
s="${LOGDIR:-log}/serial-kcboot-kext.log"
grep -anE "Jettison|OSKextRemoveKextBootstrap|equest|not found|kernelmanagerd|Waiting|load" "$s" | tail -40
