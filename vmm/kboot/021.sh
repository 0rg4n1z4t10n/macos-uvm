# kcboot idles: max_cpus_initialized and startup_phase, with addresses from the KDK's dSYM moved to the collection's layout.
cd "$OUT"
dw=$(find kdk/x -path "*kernel.dSYM/Contents/Resources/DWARF/kernel" | head -1); echo "dSYM: ${dw:-none}"
src=${dw:-$(find kdk/x -path "*System/Library/Kernels/kernel" -type f | head -1)}
python3 "$GITHUB_WORKSPACE/vmm/tools/kdkaddr.py" "$src" vm/boot.kc _max_cpus_initialized _startup_phase _machine_info | tee addrs.txt
peek=$(awk '/phys/ {printf "%s,", $NF}' addrs.txt)
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
"$T" kcboot-peek3 PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W BOOT_TIMEOUT=40 KCBOOT=1 UVM_VMM_TRACE=15 UVM_VMM_PEEK="${peek%,}"
grep -a "peek" vm/vmm.err | tail -6
