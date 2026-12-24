# Collections with Apple's own kernel: the original, the minimal set and a leaner one.
cd "$OUT"; . ./kdkroot.txt; export KDKROOT BOOT_TIMEOUT=100; . "$GITHUB_WORKSPACE/vmm/kernel/rounds.sh"
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
python3 "$K/kcset.py" "$KDKROOT" "$K/sets/lean.txt" --out kc/lean.txt | tail -1
python3 "$K/kcset.py" "$KDKROOT" "$K/sets/minimal.txt" --out kc/minimal.txt | tail -1
for s in minimal lean; do
  cat "$K/sets/extra.txt" >> kc/$s.txt; sort -u -o kc/$s.txt kc/$s.txt
  "$K/mkkc.sh" "$KDKROOT/System/Library/Kernels/kernel" kc/$s.txt kc/$s.kc > log/mkkc-$s.txt 2>&1 || { grep -i -E "error|could not|missing|not found|undefined" log/mkkc-$s.txt | head -30; tail -5 log/mkkc-$s.txt; }
done; ls -la kc/*.kc
variant() { use_kc "$1"; }
rounds apple minimal lean
