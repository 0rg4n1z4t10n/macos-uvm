# The new defaults on another Mac: five direct boots (kernel thread's arguments, FRESH_MEMORY, virtio-blk,
# 4 GB, 4 CPUs), then direct-boot.sh itself twice with no settings (the second with the collection cached).
W=$GITHUB_WORKSPACE B=$W/vmm/ci
cd "$W" && make -C vmm/hv -j"$(sysctl -n hw.ncpu)" > "$OUT/make.log" 2>&1 || { grep -B2 -A3 "error" "$OUT/make.log" | head -40; exit 1; }
cd "$OUT"
[ -x "$W/vmm/guest/build/uvm-init" ] || make -C "$W/vmm/guest" > make-guest.log 2>&1
. "$B/image.sh"
K=com.apple.security.uvm-names-network-interfaces
[ -f rec-quiet.cdr ] || image quiet UNCOMPRESS=System/Library/dyld BOOT_ARGS="serial=0" NETKEY=$K
cc -O2 -o "$OUT/hostbench" "$W/vmm/tools/hostbench.c" && "$OUT/hostbench" rec-quiet.cdr
A="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"
for i in 1 2 3 4 5; do boot quiet def-$i KCBOOT=1 BOOT_ARGS="$A" NETKEY=$K UVM_VMM_FRESH_MEMORY=1; done
"$B/vm-down.sh" > /dev/null 2>&1
for i in 1 2; do
  t0=$(python3 -c 'import time; print(time.time())')
  NET=1 NETKEY=$K "$B/direct-boot.sh" rec-quiet.cdr dvm
  sudo python3 "$B/uvmctl.py" --vsock dvm --wait 60 exec -- /usr/bin/true
  python3 -c "import time; print('direct-boot.sh run $i: first command %.2f s after the command started' % (time.time() - $t0))"
  grep -a "kcboot:" dvm/vmm.err | head -2
  "$B/direct-boot.sh" --stop dvm
done
"$OUT/hostbench" rec-quiet.cdr
