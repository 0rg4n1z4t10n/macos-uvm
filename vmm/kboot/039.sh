# nvram-log=1: AppleEFIRuntime turns on NVRAM logging only after its checks pass, and AppleEFINVRAM
# logs each step. Which of the two gets how far?
cd "$OUT"
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
"$T" kcboot-nvlog PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W BOOT_TIMEOUT=40 KCBOOT=1 BOOT_ARGS="serial=3 nvram-log=1"
s="${LOGDIR:-log}/serial-kcboot-nvlog.log"
grep -anE -i "nvram|efi|AppleEFI" "$s" | head -40
