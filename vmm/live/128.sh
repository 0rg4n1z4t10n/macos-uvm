# Builds the merged VMM and the guest programs.
cd "$GITHUB_WORKSPACE" && make -C vmm/hv -j4 > "$OUT/make.log" 2>&1 || { grep -B2 -A3 "error" "$OUT/make.log" | head -40; exit 1; }
make -C vmm/guest 2>&1 | grep -E "error:|warning:"; cd "$OUT"
