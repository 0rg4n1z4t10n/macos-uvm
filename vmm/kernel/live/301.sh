# The kit (Apple's signature first), XNU's headers and one plain boot at the same time, and the recovery's own collection.
set -o pipefail
git config --global http.lowSpeedLimit 500; git config --global http.lowSpeedTime 25
cd "$GITHUB_WORKSPACE" && make -C vmm/hv -j"$(sysctl -n hw.ncpu)" > "$OUT/make.log" 2>&1 || { grep -A3 error "$OUT/make.log" | head -40; exit 1; }
cd "$OUT"; K="$GITHUB_WORKSPACE/vmm/kernel"; mkdir -p kc prof
sysctl -n machdep.cpu.brand_string hw.memsize hw.ncpu; xcodebuild -version
"$K/kdk.sh" | tee kdkroot.txt || exit 1
. ./kdkroot.txt; export KDKROOT WORK=$OUT/xnu-work; df -h / | tail -1
sudo mdutil -a -i off > /dev/null 2>&1
"$K/build-xnu.sh" fetch deps headers > /dev/null 2> log/xnu-headers.txt & build=$!
for i in 1 2 3; do
  "$GITHUB_WORKSPACE/vmm/ci/trial.sh" first-$i $([ $i = 1 ] && echo REBUILD=1) BOOT_TIMEOUT=150 PID1=1 FB=0 NET=1 VSOCK=1 SMC=1 VMM_FLAGS=-W 2>&1 | grep ROW
  grep -q "UVM-SHELL ready" log/serial-first-$i.log && break
  tail -15 log/noshell-first-$i.txt
done
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"; "$K/kc.sh" get vm/uvmrec.cdr kc/apple.kc; cp "$K/sets/loaded.txt" kc/
wait $build; rc=$?; cat "$WORK/logs/times.log"; [ $rc = 0 ] || tail -40 log/xnu-headers.txt
ls -la kc; exit $rc
