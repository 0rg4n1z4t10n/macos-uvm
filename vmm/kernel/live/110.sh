# Our kernel, patched one step at a time, against the unmodified build. "serial": whole strings to the serial port (0001) and the two
# missing calls (0002); "mfree": the same plus 0003, unmapping freed boot memory in runs. Three rounds.
cd "$OUT"; . ./kdkroot.txt; export KDKROOT WORK=$OUT/xnu-work
K="$GITHUB_WORKSPACE/vmm/kernel"; T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
set=$(ls kc/own-*.kc | sed 's/.*own-\(.*\)\.kc/\1/' | head -1); [ -n "$set" ] || set=minimal
p=("$K"/patches/0001-*.patch "$K"/patches/0002-*.patch)
for k in serial mfree; do
  [ $k = mfree ] && p+=("$K"/patches/0003-*.patch)
  VARIANT=patched PATCHES="${p[*]}" "$K/build-xnu.sh" > kernel-$k.txt 2> log/xnu-build-$k.txt; rc=$?
  tail -1 "$WORK/logs/times.log"; grep -v "missing: " log/xnu-build-$k.txt | tail -12 | cut -c1-200
  kernel=$(sed -n 's/^KERNEL=\([^ ]*\).*/\1/p' kernel-$k.txt); [ $rc = 0 ] && [ -f "$kernel" ] || { f=$(ls -t "$WORK"/logs/kernel.patched*.log | head -1); grep -nE "error:|Undefined|\*\*\*" "$f" | head -30; exit 1; }
  "$K/mkkc.sh" "$kernel" kc/$set.txt kc/$k-$set.kc > log/mkkc-$k.txt 2>&1 || { tail -20 log/mkkc-$k.txt | cut -c1-600; exit 1; }
done
base=(PID1=1 FB=0 NET=1 VSOCK=1 SMC=1 VMM_FLAGS=-W BOOT_ARGS="serial=3 -unsafe_kernel_text")
echo "ROW tag                  fw kernel   pid1   init  shell (s from VMM start, host clock)"
for v in a b c; do for k in own serial mfree; do
  "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"; "$K/kc.sh" put vm/uvmrec.cdr kc/$k-$set.kc > /dev/null
  BOOT_TIMEOUT=100 "$T" $k-$v "${base[@]}"
done; done 2>&1 | grep --line-buffered -v "Terminated\|sleep 0.05\|vsock.py\|^done"
