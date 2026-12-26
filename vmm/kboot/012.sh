# kcboot idles before the BSD layer: one processor only, then IOKit's own start/match log.
cd "$GITHUB_WORKSPACE" && make -C vmm/hv -j"$(sysctl -n hw.ncpu)" > "$OUT/make.log" 2>&1 || { grep -B2 -A3 "error" "$OUT/make.log" | head -40; exit 1; }
cd "$OUT"
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
base=(PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W BOOT_TIMEOUT=50 KCBOOT=1)
"$T" kcboot-1cpu "${base[@]}" CPUS=1
tail -4 vm/serial.log | cut -c1-150
"$T" kcboot-io "${base[@]}" BOOT_ARGS="serial=3 io=0x6"
grep -a -c . vm/serial.log; grep -a -i "start\b\|started\|matching\|waiting" vm/serial.log | tail -40 | cut -c1-170
