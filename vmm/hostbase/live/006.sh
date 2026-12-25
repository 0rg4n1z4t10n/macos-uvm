# 004 again with a network card and our network program let in (NETKEY), as the product has it. Without them our network service falls back to
# Apple's configd (005's trace), which keeps the processors busy while the first command runs. Five more starts each, in turns.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"
export NET=1; grep -aq "$KEY" kit/boot.kc || python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"
cat hfs/disk.img apfs.cdr > /dev/null
for r in 11 12 13 14 15; do
  if ((r % 2)); then pair="hfs apfs"; else pair="apfs hfs"; fi
  for k in $pair; do one $k-$r; down $k-$r; rm -f "vm-$k-$r/boot.kc"; done
done
mkdir net; cp log/steps-*-1[1-5].txt net; python3 "$W/vmm/kernel/steps.py" net apfs hfs < log/rows.txt
