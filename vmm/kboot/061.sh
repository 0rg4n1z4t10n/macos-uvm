# The kernel thread's settings against memory size, direct boot, virtio-blk, interleaved; eight starts with
# the image build. With: serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1 and UVM_VMM_FRESH_MEMORY=1.
W=$GITHUB_WORKSPACE
cd "$W" && make -C vmm/hv -j"$(sysctl -n hw.ncpu)" > "$OUT/make.log" 2>&1 || { grep -B2 -A3 "error" "$OUT/make.log" | head -40; exit 1; }
cd "$OUT"
[ -x "$W/vmm/guest/build/uvm-init" ] || make -C "$W/vmm/guest" > make-guest.log 2>&1
. "$W/vmm/ci/image.sh"
K=com.apple.security.uvm-names-network-interfaces
[ -f rec-quiet.cdr ] || image quiet UNCOMPRESS=System/Library/dyld BOOT_ARGS="serial=0" NETKEY=$K
cc -O2 -o "$OUT/hostbench" "$W/vmm/tools/hostbench.c" && "$OUT/hostbench" rec-quiet.cdr
A="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"
w() { boot quiet with-$1-$2 KCBOOT=1 BOOT_ARGS="$A" NETKEY=$K MEM=$1 UVM_VMM_FRESH_MEMORY=1; }
n() { boot quiet without-$1-$2 KCBOOT=1 BOOT_ARGS="serial=0" NETKEY=$K MEM=$1; }
w 4G a; grep -a "kcboot:" vm/vmm.err | head -3
n 4G a; w 8G a; w 2G a; w 4G b; n 4G b; w 8G b
"$OUT/hostbench" rec-quiet.cdr
