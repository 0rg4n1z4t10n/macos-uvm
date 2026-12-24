# 030-041 ran the VMM built at session start, without system-id or the NVRAM stubs: rebuild, then boot.
cd "$GITHUB_WORKSPACE" && make -C vmm/hv -j"$(sysctl -n hw.ncpu)" > "$OUT/make.log" 2>&1 || { grep -B2 -A3 "error" "$OUT/make.log" | head -40; exit 1; }
cd "$OUT"
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
"$T" kcboot-built PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W BOOT_TIMEOUT=60 KCBOOT=1 UVM_VMM_TRACE=20 UVM_VMM_PEEK=0x1336048
grep -a "peek" vm/vmm.err | tail -2
s="${LOGDIR:-log}/serial-kcboot-built.log"
grep -anE "Copyright|BSD root|rooting|panic|uvm" "$s" | head -20
tail -c 1500 "$s"
