# Rebuild uvm-vmm with the merged vmm/hv, then Apple's kernel: firmware path against direct boot, with the
# control channel thread's process 1 and agent, dyld unpacked, kernel messages off serial, network naming
# by entitlement; first command and network ready: five direct boots, then two through firmware.
cd "$GITHUB_WORKSPACE" && make -C vmm/hv -j"$(sysctl -n hw.ncpu)" > "$OUT/make.log" 2>&1 || { grep -B2 -A3 "error" "$OUT/make.log" | head -40; exit 1; }
make -C vmm/guest > "$OUT/make-guest.log" 2>&1 || tail -20 "$OUT/make-guest.log"
cd "$OUT"
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
K=com.apple.security.uvm-names-network-interfaces
image quiet UNCOMPRESS=System/Library/dyld BOOT_ARGS="serial=0" NETKEY=$K
rm -f vm/boot.kc
t() { case $1 in fw) boot quiet fw-$2 BOOT_ARGS="serial=0" NETKEY=$K ;; kc) boot quiet kc-$2 KCBOOT=1 BOOT_ARGS="serial=0" NETKEY=$K ;; esac; }
for i in 1 2 3 4 5; do t kc $i; done
for i in 1 2; do t fw $i; done
