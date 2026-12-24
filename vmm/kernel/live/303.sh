# Our kernel unmodified, then with patches 0001 and 0002, then 0003 as well; a collection for each.
cd "$OUT"; . ./kdkroot.txt; export KDKROOT WORK=$OUT/xnu-work; K="$GITHUB_WORKSPACE/vmm/kernel"; set=loaded
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
p=("$K"/patches/0001-*.patch "$K"/patches/0002-*.patch)
for k in own serial mfree; do
  [ $k = mfree ] && p+=("$K"/patches/0003-*.patch)
  if [ $k = own ]; then v=stock q=; else v=patched q="${p[*]}"; fi
  VARIANT=$v PATCHES=$q "$K/build-xnu.sh" kernel check > kernel-$k.txt 2> log/xnu-build-$k.txt || { tail -20 log/xnu-build-$k.txt | cut -c1-300; exit 1; }
  kernel=$(sed -n 's/^KERNEL=\([^ ]*\).*/\1/p' kernel-$k.txt); tail -1 "$WORK/logs/times.log"
  "$K/mkkc.sh" "$kernel" kc/$set.txt kc/$k-$set.kc > log/mkkc-$k.txt 2>&1 || { grep -i -E "error|could not|missing|not found|undefined" log/mkkc-$k.txt | head -20 | cut -c1-300; exit 1; }
  python3 "$K/kcinfo.py" kc/$k-$set.kc | head -1
done
"$K/mkkc.sh" "$KDKROOT/System/Library/Kernels/kernel" kc/$set.txt kc/$set.kc > log/mkkc-apple.txt 2>&1; ls -la kc
