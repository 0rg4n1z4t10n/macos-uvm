# 048 again on a new Mac (the last one was lost): image first, then 2 GB and 2 CPUs against 4 GB and
# 4 CPUs on the direct boot, three boots each, interleaved; VMM marks once.
cd "$GITHUB_WORKSPACE" && make -C vmm/hv -j"$(sysctl -n hw.ncpu)" > "$OUT/make.log" 2>&1 || { grep -B2 -A3 "error" "$OUT/make.log" | head -40; exit 1; }
cd "$OUT"
[ -x "$GITHUB_WORKSPACE/vmm/guest/build/uvm-init" ] || make -C "$GITHUB_WORKSPACE/vmm/guest" > make-guest.log 2>&1
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
K=com.apple.security.uvm-names-network-interfaces
[ -f rec-quiet.cdr ] || image quiet UNCOMPRESS=System/Library/dyld BOOT_ARGS="serial=0" NETKEY=$K
rm -f vm/boot.kc
boot quiet marks KCBOOT=1 BOOT_ARGS="serial=0" NETKEY=$K UVM_VMM_MARKS=1; grep -a -i "mark" vm/vmm.err | head -20
t() { case $1 in base) boot quiet base-$2 KCBOOT=1 BOOT_ARGS="serial=0" NETKEY=$K ;; m2) boot quiet m2-$2 KCBOOT=1 BOOT_ARGS="serial=0" NETKEY=$K MEM=2G ;; c2) boot quiet c2-$2 KCBOOT=1 BOOT_ARGS="serial=0" NETKEY=$K CPUS=2 ;; esac; }
for k in m2 c2 base; do t $k a; done; for k in base m2 c2; do t $k b; done; for k in c2 base m2; do t $k c; done
