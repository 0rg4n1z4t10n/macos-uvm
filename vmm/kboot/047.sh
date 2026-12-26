# The KVM thread's second batch (2 MB-aligned guest memory, TSC-deadline timer fixes, collection read straight
# into guest memory): rebuild and five direct boots, same image and settings as 044's kc-1..5 on this Mac.
cd "$GITHUB_WORKSPACE" && make -C vmm/hv -j"$(sysctl -n hw.ncpu)" > "$OUT/make.log" 2>&1 || { grep -B2 -A3 "error" "$OUT/make.log" | head -40; exit 1; }
cd "$OUT"
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
K=com.apple.security.uvm-names-network-interfaces
for i in 1 2 3 4 5; do boot quiet kb2-$i KCBOOT=1 BOOT_ARGS="serial=0" NETKEY=$K UVM_VMM_MARKS=1; done
grep -a "mark\|uvm-vmm:" vm/vmm.err | head -20
