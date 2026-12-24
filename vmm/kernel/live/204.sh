# Our kernel, patched one step at a time, against the unmodified build. "serial": whole strings to the serial port (0001) and the two
# missing calls (0002); "mfree": the same plus 0003, unmapping freed boot memory in runs. Three rounds.
cd "$OUT"; . ./kdkroot.txt; export KDKROOT WORK=$OUT/xnu-work
K="$GITHUB_WORKSPACE/vmm/kernel"; T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"; set=loaded
base=(PID1=1 FB=0 NET=1 VSOCK=1 SMC=1 VMM_FLAGS=-W BOOT_ARGS="serial=3 -unsafe_kernel_text")
echo "ROW tag                  fw kernel   pid1   init  shell (s from VMM start, host clock)"
for v in a b c; do for k in own serial mfree; do
  "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"; "$K/kc.sh" put vm/uvmrec.cdr kc/$k-$set.kc > /dev/null
  BOOT_TIMEOUT=100 "$T" $k-$v "${base[@]}"
done; done 2>&1 | grep --line-buffered -v "Terminated\|sleep 0.05\|vsock.py\|^done"
