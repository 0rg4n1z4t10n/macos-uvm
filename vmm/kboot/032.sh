# On Intel the kernel publishes IOPlatformUUID only when an NVRAM controller registers
# (IOPlatformExpert::registerNVRAMController), and Apple's EFI NVRAM driver needs the runtime services.
# kcboot's GetVariable/GetNextVariableName now answer NOT_FOUND and SetVariable SUCCESS.
cd "$OUT"
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
"$T" kcboot-nvram REBUILD=1 PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W BOOT_TIMEOUT=60 KCBOOT=1
s="${LOGDIR:-log}/serial-kcboot-nvram.log"
grep -anE "Copyright|BSD root|NVRAM|nvram|panic|uvm" "$s" | head -20
tail -c 2000 "$s"
