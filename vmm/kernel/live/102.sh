# Apple's public XNU (xnu-11417.140.69), unmodified, for x86_64; then compare it with the kit's kernel.
git config --global http.lowSpeedLimit 500; git config --global http.lowSpeedTime 25
cd "$OUT"; . ./kdkroot.txt; export KDKROOT WORK=$OUT/xnu-work
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
"$GITHUB_WORKSPACE/vmm/kernel/build-xnu.sh" > kernel-path.txt 2> log/xnu-build.txt; rc=$?
cat "$WORK/logs/times.log"; tail -40 log/xnu-build.txt; cat kernel-path.txt; df -h / | tail -1
[ $rc = 0 ] || for f in $(ls -t "$WORK"/logs/*.log | head -3); do echo "== $f"; grep -nE "error:|Undefined|not found|\*\*\*" "$f" | head -40; tail -25 "$f"; done
exit $rc
