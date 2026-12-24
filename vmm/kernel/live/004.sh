# Memory: how the size and the way the host backs it change the boot. Three rounds, interleaved.
cd "$OUT"
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
base=(PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W)
echo "ROW tag                  fw kernel   pid1   init  shell (s from VMM start, host clock)"
for v in a b c; do
  "$T" 4g-$v "${base[@]}"
  "$T" 3g-$v "${base[@]}" MEM=3G
  "$T" 2g-$v "${base[@]}" MEM=2G
  "$T" delay3-$v "${base[@]}" BOOT_ARGS="serial=3 delay_above_gb=3"
  "$T" until-$v "${base[@]}" UVM_VMM_RUN_UNTIL=1
  "$T" nonotes-$v "${base[@]}" UVM_VMM_NOTES=0
  "$T" touch-$v "${base[@]}" UVM_VMM_TOUCH_MB=256
  "$T" super-$v "${base[@]}" UVM_VMM_SUPERPAGES=1
  grep -h "2 MB pages" vm/vmm.err
done 2>&1 | grep -v "Terminated\|sleep 0.05\|vsock.py\|^done"
