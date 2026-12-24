# 2 GB and 2 CPUs against 4 GB and 4 CPUs on the direct boot, two boots each, interleaved; both sides on virtio-blk.
cd "$OUT"
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
K=com.apple.security.uvm-names-network-interfaces
cp -p "$OUT/core-after" "$GITHUB_WORKSPACE/vmm/hv/build/uvm-vmm-core"
t() { case $1 in base) boot quiet base-$2 KCBOOT=1 BOOT_ARGS="serial=0" NETKEY=$K ;; m2) boot quiet m2-$2 KCBOOT=1 BOOT_ARGS="serial=0" NETKEY=$K MEM=2G ;; c2) boot quiet c2-$2 KCBOOT=1 BOOT_ARGS="serial=0" NETKEY=$K CPUS=2 ;; esac; }
t m2 a; t c2 a; t base a; t base b; t m2 b; t c2 b
