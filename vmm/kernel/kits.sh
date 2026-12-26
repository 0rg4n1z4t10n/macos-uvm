# The kit (Apple's signature first), the collections with Apple's kernel (kc/apple-SET.kc, drivers of sets/SET.txt), the boot image.
set -o pipefail
git config --global http.lowSpeedLimit 500; git config --global http.lowSpeedTime 25
K="$GITHUB_WORKSPACE/vmm/kernel"; mkdir -p kc vm best/vm
make -C "$GITHUB_WORKSPACE/vmm/hv" -j"$(sysctl -n hw.ncpu)" > make.log 2>&1 || { grep -A3 error make.log | head -40; exit 1; }
make -C "$GITHUB_WORKSPACE/vmm/guest" 2>&1 | grep -iE "error|warning"
sysctl -n machdep.cpu.brand_string hw.memsize hw.ncpu
"$K/kdk.sh" | tee kdkroot.txt | grep -E "Status|KDKROOT" || exit 1
. ./kdkroot.txt; export KDKROOT WORK=$OUT/xnu-work
for i in 1 2 3 4 5; do
  rm -rf bins; perl -e 'alarm 90; exec @ARGV' git clone -q --depth 1 -b vmm-logs/bins-0e4031d39ef1-49c0777b81f8 "https://github.com/$GITHUB_REPOSITORY" bins && break; sleep 5
done; [ -d bins/oc ] || exit 1
(
  cp "$K/sets/loaded.txt" kc/loaded.txt
  for s in minimal lean; do
    python3 "$K/kcset.py" "$KDKROOT" "$K/sets/$s.txt" --out kc/$s.txt | tail -1; cat "$K/sets/extra.txt" >> kc/$s.txt; sort -u -o kc/$s.txt kc/$s.txt
  done
  for s in loaded minimal lean; do
    "$K/mkkc.sh" "$KDKROOT/System/Library/Kernels/kernel" kc/$s.txt kc/apple-$s.kc > log/mkkc-apple-$s.txt 2>&1 || grep -iE "error|could not|missing|undefined" log/mkkc-apple-$s.txt | head -5 | cut -c1-300
  done
) & collections=$!
(
  cd best/vm && "$GITHUB_WORKSPACE/vmm/ci/get-basesystem.sh" &&
  : > empty.txt && WARM=$PWD/empty.txt UNCOMPRESS=System/Library/dyld MODE=session EARLY=1 INSPECT=0 PID1=uvm "$GITHUB_WORKSPACE/vmm/recovery/mkrecovery.sh" "$PWD/BaseSystem.cdr" "$OUT/best/rec-dyld.cdr" "$PWD/facts.txt" &&
  "$K/kc.sh" get "$OUT/best/rec-dyld.cdr" "$OUT/kc/image.kc"
)
wait $collections; [ -f best/rec-dyld.cdr ] || exit 1
sudo chown "$USER" kc/image.kc; ls -la kc best/*.cdr
