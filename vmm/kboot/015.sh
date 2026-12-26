# kcboot with more of boot.efi's device tree entries (boot file, platform and SMC identifiers).
cd "$GITHUB_WORKSPACE" && make -C vmm/hv -j"$(sysctl -n hw.ncpu)" > "$OUT/make.log" 2>&1 || { grep -B2 -A3 "error" "$OUT/make.log" | head -40; exit 1; }
cd "$OUT"
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
"$T" kcboot-dt PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W BOOT_TIMEOUT=45 KCBOOT=1
grep -a kcboot vm/vmm.err | head -3; tail -4 vm/serial.log | cut -c1-150
