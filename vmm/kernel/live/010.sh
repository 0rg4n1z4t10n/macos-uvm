# Our kernel with whole strings sent to the serial port (patch 0001) and the two missing calls (0002), against the unmodified build. Three rounds.
cd "$OUT"; . ./kdkroot.txt; export KDKROOT WORK=$OUT/xnu-work
K="$GITHUB_WORKSPACE/vmm/kernel"; T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
VARIANT=patched PATCHES="$K/patches/0001-serial-write-whole-strings-in-a-VM.patch $K/patches/0002-file_vnode_ext-and-vnode_hasmultipath.patch" "$K/build-xnu.sh" > kernel-patched.txt 2> log/xnu-build-patched.txt; rc=$?
tail -4 "$WORK/logs/times.log"; grep -v "missing: " log/xnu-build-patched.txt | tail -25
kernel=$(sed -n 's/^KERNEL=\([^ ]*\).*/\1/p' kernel-patched.txt); [ $rc = 0 ] && [ -f "$kernel" ] || { f=$(ls -t "$WORK"/logs/kernel.patched*.log | head -1); grep -nE "error:|Undefined|\*\*\*" "$f" | head -30; exit 1; }
set=$(ls kc/own-*.kc | sed 's/.*own-\(.*\)\.kc/\1/' | head -1); [ -n "$set" ] || set=minimal
"$K/mkkc.sh" "$kernel" kc/$set.txt kc/patched-$set.kc > log/mkkc-patched.txt 2>&1 || { tail -20 log/mkkc-patched.txt | cut -c1-600; exit 1; }
base=(PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W BOOT_ARGS="serial=3 -unsafe_kernel_text")
echo "ROW tag                  fw kernel   pid1   init  shell (s from VMM start, host clock)"
for v in a b c; do for k in own patched; do
  "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"; "$K/kc.sh" put vm/uvmrec.cdr kc/$k-$set.kc > /dev/null
  BOOT_TIMEOUT=100 "$T" $k-$v "${base[@]}"
done; done 2>&1 | grep --line-buffered -v "Terminated\|sleep 0.05\|vsock.py\|^done"
