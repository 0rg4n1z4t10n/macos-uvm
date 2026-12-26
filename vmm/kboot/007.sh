# Direct boot step 2: uvm-vmm loads recovery's kernel collection itself (-f kcboot), no firmware, OpenCore or boot.efi.
cd "$GITHUB_WORKSPACE" && make -C vmm/hv -j"$(sysctl -n hw.ncpu)" > "$OUT/make.log" 2>&1 || { grep -B2 -A3 "error" "$OUT/make.log" | head -40; exit 1; }
cd "$OUT"
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
base=(PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W BOOT_TIMEOUT=120)
"$T" kcboot-a "${base[@]}" KCBOOT=1
grep -a kcboot vm/vmm.err; cat vm/boot-uuid; head -40 vm/serial.log | cut -c1-160; echo ...; tail -25 vm/serial.log | cut -c1-160
