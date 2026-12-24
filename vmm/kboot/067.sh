# 065 again the way the process-1 thread builds its images (KCBOOT=1, dyld itself unpacked too): boot flags 0x49
# on their own against 0x79 with process 1 = uvm-init, then the static process 1 (PID1=uvm) as a separate
# variant with 0x49; direct boot with the current defaults. Eight starts.
W=$GITHUB_WORKSPACE B=$W/vmm/ci
cd "$W" && make -C vmm/hv -j"$(sysctl -n hw.ncpu)" > "$OUT/make.log" 2>&1 || { grep -B2 -A3 "error" "$OUT/make.log" | head -40; exit 1; }
cd "$OUT"
. "$B/image.sh"
cc -O2 -o "$OUT/hostbench" "$W/vmm/tools/hostbench.c"
A="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"
export UNCOMPRESS="System/Library/dyld usr/lib/dyld" KCBOOT=1 NETKEY=$KEY
image dyn PID1=uvm-init BOOT_ARGS="$A" UVM_VMM_FRESH_MEMORY=1
image stat BOOT_ARGS="$A" UVM_VMM_FRESH_MEMORY=1
ls -l rec-*.cdr
"$OUT/hostbench" rec-dyn.cdr
d() { local k=$1 t=$2; shift 2; boot "$k" "$t" BOOT_ARGS="$A" UVM_VMM_FRESH_MEMORY=1 "$@"; }
d dyn f79-a PID1=uvm-init UVM_VMM_BOOT_FLAGS=0x79; d dyn f49-a PID1=uvm-init
d dyn f79-b PID1=uvm-init UVM_VMM_BOOT_FLAGS=0x79; d dyn f49-b PID1=uvm-init
d stat st-a; d stat st-b
"$OUT/hostbench" rec-dyn.cdr
