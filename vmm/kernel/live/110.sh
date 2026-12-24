# Memory: how its size and the way the host backs it change the boot. Three rounds, interleaved.
# "fast" is the firmware thread's uvm-vmm-core (branch claude/fast-firmware-d8azl1).
cd "$OUT"; "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"; "$GITHUB_WORKSPACE/vmm/kernel/kc.sh" put vm/uvmrec.cdr kc/apple.kc > /dev/null
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
base=(PID1=1 FB=0 NET=1 VSOCK=1 SMC=1 VMM_FLAGS=-W)
git clone -q --depth 1 -b claude/fast-firmware-d8azl1 "https://github.com/$GITHUB_REPOSITORY" fast && git -C fast log -1 --oneline
make -C fast/vmm/hv -j"$(sysctl -n hw.ncpu)" build/uvm-vmm-core > fast.log 2>&1 || grep -A3 error fast.log | head -20
F=$OUT/fast/vmm/hv/build/uvm-vmm-core
echo "ROW tag                  fw kernel   pid1   init  shell (s from VMM start, host clock)"
for v in a b c; do
  "$T" 4g-$v "${base[@]}"
  "$T" 3g-$v "${base[@]}" MEM=3G
  "$T" 2g-$v "${base[@]}" MEM=2G
  "$T" delay3-$v "${base[@]}" BOOT_ARGS="serial=3 delay_above_gb=3"
  [ -x "$F" ] || continue
  export VMM_CORE=$F
  "$T" fast-$v "${base[@]}" UVM_VMM_RUN_UNTIL=1
  "$T" fast2m-$v "${base[@]}" UVM_VMM_RUN_UNTIL=1 UVM_VMM_MEM=superpage UVM_VMM_MEM_MB=2048
  grep -h -i "superpage\|2 MB" vm/vmm.err | head -3
  "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"; unset VMM_CORE
done 2>&1 | grep --line-buffered -v "Terminated\|sleep 0.05\|vsock.py\|^done"
for f in 4g fast fast2m delay3; do echo "== $f"; grep -h "init/release time\|delaying init" log/serial-$f-?.log; done
