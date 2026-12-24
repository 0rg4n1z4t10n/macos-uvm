# The direct boot again: kcboot now enters the kernel at its entry point (a collection made by kmutil doesn't begin with it), and
# the prints show their addresses.
cd "$GITHUB_WORKSPACE" && make -C vmm/hv -j"$(sysctl -n hw.ncpu)" > "$OUT/make.log" 2>&1 || { grep -A3 error "$OUT/make.log" | head -40; exit 1; }
cd "$OUT"; . ./kdkroot.txt; export KDKROOT WORK=$OUT/xnu-work
"$GITHUB_WORKSPACE/vmm/kernel/kcboot-trace.sh"; grep -a kcboot: log/noshell-kcboot-trace.txt | head -2
