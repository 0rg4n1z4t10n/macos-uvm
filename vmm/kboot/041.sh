# Was the platform UUID generated? Peek gIOPlatformUUIDAndSerialDone while kcboot idles.
cd "$OUT"
dw=$(find kdk/x -path "*kernel.dSYM/Contents/Resources/DWARF/kernel" | head -1)
python3 "$GITHUB_WORKSPACE/vmm/tools/kdkaddr.py" "$dw" vm/boot.kc _gIOPlatformUUIDAndSerialDone _gIOOptionsEntry _gIOPlatform | tee a41.txt
peek=$(awk '/phys/ {printf "%s,", $NF}' a41.txt)
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
"$T" kcboot-uuidpeek PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W BOOT_TIMEOUT=30 KCBOOT=1 UVM_VMM_TRACE=12 UVM_VMM_PEEK="${peek%,}"
grep -a "peek" vm/vmm.err | tail -3
