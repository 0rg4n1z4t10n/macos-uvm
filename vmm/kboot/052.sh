# The disks on virtio-blk with -W (no MSI-X for virtio) against AHCI, direct boot, interleaved; -W alone
# on AHCI once. Six starts, so a session with the setup stays near eight.
cd "$OUT"
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
K=com.apple.security.uvm-names-network-interfaces
cp -p "$OUT/core-after" "$GITHUB_WORKSPACE/vmm/hv/build/uvm-vmm-core"
v() { boot quiet vblk-$1 KCBOOT=1 BOOT_ARGS="serial=0" NETKEY=$K VMM_FLAGS="-W" RECDEV=virtio-blk DATADEV=virtio-blk; }
b() { boot quiet ahci-$1 KCBOOT=1 BOOT_ARGS="serial=0" NETKEY=$K; }
v 1; grep -a -i "divide\|panic\|virtio" vm/serial.log vm/vmm.err 2>/dev/null | head -10
b 1; v 2; boot quiet wonly-1 KCBOOT=1 BOOT_ARGS="serial=0" NETKEY=$K VMM_FLAGS="-W"; v 3; b 2
