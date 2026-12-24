# Builds the merged VMM and the guest programs, and makes the plain image that later scripts use.
cd "$GITHUB_WORKSPACE" && make -C vmm/hv -j4 > "$OUT/make.log" 2>&1 || { grep -B2 -A3 "error" "$OUT/make.log" | head -40; exit 1; }
make -C vmm/guest 2>&1 | grep -E "error:|warning:"; cd "$OUT"
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS=System/Library/dyld NETKEY=$KEY KCBOOT=1
image base BOOT_ARGS=serial=0; web base base-1
