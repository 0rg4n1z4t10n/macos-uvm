# x2APIC with the TSC-deadline timer (-x, UVM_VMM_TSC_DEADLINE=1) against the default, direct boot.
cd "$OUT"
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
K=com.apple.security.uvm-names-network-interfaces
cp -p "$OUT/core-after" "$GITHUB_WORKSPACE/vmm/hv/build/uvm-vmm-core"
x() { boot quiet x2-$1 KCBOOT=1 BOOT_ARGS="serial=0" NETKEY=$K VMM_FLAGS="-x" UVM_VMM_TSC_DEADLINE=1; }
b() { boot quiet xb-$1 KCBOOT=1 BOOT_ARGS="serial=0" NETKEY=$K; }
x 1; b 1; x 2; x 3; b 2
grep -a -i "x2apic\|deadline" vm/vmm.err | head -5
