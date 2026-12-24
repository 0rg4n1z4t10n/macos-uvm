# The kit (Apple's signature first), our kernel with patches 0001 and 0002 and its collection; at the same time the boot image.
set -o pipefail
git config --global http.lowSpeedLimit 500; git config --global http.lowSpeedTime 25
K="$GITHUB_WORKSPACE/vmm/kernel"; mkdir -p kc vm best/vm
make -C "$GITHUB_WORKSPACE/vmm/hv" -j"$(sysctl -n hw.ncpu)" > make.log 2>&1 || { grep -A3 error make.log | head -40; exit 1; }
make -C "$GITHUB_WORKSPACE/vmm/guest" 2>&1 | grep -iE "error|warning"
sysctl -n machdep.cpu.brand_string hw.memsize hw.ncpu
"$K/kdk.sh" | tee kdkroot.txt | grep -E "Status|KDKROOT" || exit 1
. ./kdkroot.txt; export KDKROOT WORK=$OUT/xnu-work
perl -e 'alarm 90; exec @ARGV' git clone -q --depth 1 -b vmm-logs/bins-0e4031d39ef1-49c0777b81f8 "https://github.com/$GITHUB_REPOSITORY" bins || exit 1
(
  APPLE_CORECRYPTO=1 VARIANT=patched PATCHES=$(echo "$K"/patches/0001-*.patch "$K"/patches/0002-*.patch) "$K/build-xnu.sh" > kernel-serial.txt 2> log/xnu-build-serial.txt || exit 1
  "$K/mkkc.sh" "$(sed -n 's/^KERNEL=\([^ ]*\).*/\1/p' kernel-serial.txt)" "$K/sets/loaded.txt" kc/serial-loaded.kc > log/mkkc-serial.txt 2>&1
) & build=$!
(
  cd best/vm && "$GITHUB_WORKSPACE/vmm/ci/get-basesystem.sh" &&
  UNCOMPRESS=System/Library/dyld MODE=session EARLY=1 INSPECT=0 PID1=uvm "$GITHUB_WORKSPACE/vmm/recovery/mkrecovery.sh" "$PWD/BaseSystem.cdr" "$OUT/best/rec-dyld.cdr" "$PWD/facts.txt" &&
  "$K/kc.sh" get "$OUT/best/rec-dyld.cdr" "$OUT/kc/image.kc"
); image=$?
wait $build; rc=$?; cat "$WORK/logs/times.log"; [ $rc = 0 ] || tail -30 log/xnu-build-serial.txt log/mkkc-serial.txt | cut -c1-300
ls -la kc best/*.cdr; [ $rc = 0 ] && [ $image = 0 ]
