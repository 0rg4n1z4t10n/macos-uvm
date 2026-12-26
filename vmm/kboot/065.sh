# The process-1 thread's newest image (PID1=uvm: a small static process 1 that sets kern.dyld_flags=1 and runs
# uvm-init; the library cache re-signed smaller) against the image as before (PID1=uvm-init, RESIGN=), and its
# boot flags 0x49 (now the default) against 0x79; direct boot with the current defaults. Eight starts.
W=$GITHUB_WORKSPACE B=$W/vmm/ci
cd "$W" && make -C vmm/hv -j"$(sysctl -n hw.ncpu)" > "$OUT/make.log" 2>&1 || { grep -B2 -A3 "error" "$OUT/make.log" | head -40; exit 1; }
cd "$OUT"
. "$B/image.sh"
K=com.apple.security.uvm-names-network-interfaces
cc -O2 -o "$OUT/hostbench" "$W/vmm/tools/hostbench.c"
image new UNCOMPRESS=System/Library/dyld BOOT_ARGS="serial=0" NETKEY=$K
image old UNCOMPRESS=System/Library/dyld BOOT_ARGS="serial=0" NETKEY=$K PID1=uvm-init RESIGN=
"$OUT/hostbench" rec-new.cdr
A="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"
d() { local k=$1 t=$2; shift 2; boot "$k" "$t" KCBOOT=1 BOOT_ARGS="$A" NETKEY=$K UVM_VMM_FRESH_MEMORY=1 "$@"; }
d new new-a; grep -a "dyld\|pid1" vm/serial.log 2>/dev/null | head -3
d old old-a; d new new-b; d old old-b; d new flags79-a UVM_VMM_BOOT_FLAGS=0x79; d new new-c
"$OUT/hostbench" rec-new.cdr
