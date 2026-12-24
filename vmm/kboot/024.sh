# kcboot stops in OSKextRemoveKextBootstrap (023). ml_static_mfree there allocates vm_page structs with
# Z_WAITOK: read the free page counts while it idles to see whether it waits for memory.
cd "$OUT"
dw=$(find kdk/x -path "*kernel.dSYM/Contents/Resources/DWARF/kernel" | head -1)
python3 "$GITHUB_WORKSPACE/vmm/tools/kdkaddr.py" "$dw" vm/boot.kc _vm_page_free_count _vm_page_free_wanted _vm_page_wire_count _vm_page_free_reserved _vm_page_pages_count _max_mem _sane_size _mem_actual _vm_page_free_wanted_privileged _first_avail _avail_end | tee addrs2.txt
peek=$(awk '/phys/ {printf "%s,", $NF}' addrs2.txt)
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
"$T" kcboot-mem PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W BOOT_TIMEOUT=30 KCBOOT=1 UVM_VMM_TRACE=12 UVM_VMM_PEEK="${peek%,}"
grep -a "peek" vm/vmm.err | tail -11
