# Setup for a new Mac: uvm-vmm with the KVM thread's third batch (core-after) and without the fewer-calls
# change 051db00 + 53d0fad (core-before), the guest tools, and the test image.
W=$GITHUB_WORKSPACE
mk() { make -C "$W/vmm/hv" -j"$(sysctl -n hw.ncpu)" > "$OUT/make-$1.log" 2>&1 || { grep -B2 -A3 "error" "$OUT/make-$1.log" | head -40; return 1; }; cp -p "$W/vmm/hv/build/uvm-vmm-core" "$OUT/core-$1"; }
cd "$W" && "$W/vmm/ci/vm-down.sh" > /dev/null 2>&1
for c in 53d0fad 051db00; do patch -R -p1 -f -s < "$W/vmm/kboot/050-$c.diff" || exit 1; done
mk before || exit 1
git -C "$W" checkout -- vmm/hv/src
mk after || exit 1
ls -l "$OUT"/core-*
cd "$OUT"
[ -x "$W/vmm/guest/build/uvm-init" ] || make -C "$W/vmm/guest" > make-guest.log 2>&1
. "$W/vmm/ci/image.sh"
K=com.apple.security.uvm-names-network-interfaces
[ -f rec-quiet.cdr ] || image quiet UNCOMPRESS=System/Library/dyld BOOT_ARGS="serial=0" NETKEY=$K
ls -l rec-quiet.cdr
cc -O2 -o "$OUT/hostbench" "$W/vmm/tools/hostbench.c" && "$OUT/hostbench" "$OUT/rec-quiet.cdr"
