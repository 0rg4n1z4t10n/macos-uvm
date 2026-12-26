# kcboot now passes /efi/platform system-id (Apple's kernel waits for IOPlatformUUID, built from it,
# before freeing the boot-only segments). Does the direct boot reach process 1 and the shell?
cd "$OUT"
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
"$T" kcboot-sysid REBUILD=1 PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W BOOT_TIMEOUT=60 KCBOOT=1
s="${LOGDIR:-log}/serial-kcboot-sysid.log"
grep -anE "Copyright|BSD root|IOPlatformUUID|init|panic|uvm" "$s" | head -20
tail -c 2500 "$s"
"$T" kcboot-sysid2 PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W BOOT_TIMEOUT=60 KCBOOT=1
"$T" pid1-ref PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W BOOT_TIMEOUT=90
