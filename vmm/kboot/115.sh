# The versions thread's patches 0003 to 0008 (112.patch) against today's VMM on this Mac's macOS (15 here, after 114 in the same session): the same kernel changes
# (kcboot's lines), the same NETKEY change of the kernel collection, and three starts each in turns.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; build || exit 1
cc -O2 -Wall -Wextra -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c" || exit 1
rm -rf new && mkdir new && cp -R "$W/vmm" new/ && (cd new && patch -s -p1 < "$W/vmm/kboot/112.patch") && make -C new/vmm/hv -j"$(sysctl -n hw.ncpu)" > make-new.log 2>&1 || { tail -20 make-new.log; exit 1; }
sw_vers | tr '\n' ' '; echo
guard
"$B/get-basesystem.sh"
WARMLIST=0 "$B/mkbase.sh" base > mkbase.log 2>&1; grep -a "made in" mkbase.log | cut -c1-80; [ -f base/disk.img ] || { tail -20 mkbase.log; exit 1; }
cp base/boot.kc k-old.kc; cp base/boot.kc k-new.kc
python3 "$W/vmm/guest/netkey.py" k-old.kc "$KEY" > netkey-old.txt 2>&1; echo "netkey old: $? $(tail -1 netkey-old.txt)"
python3 new/vmm/guest/netkey.py k-new.kc "$KEY" > netkey-new.txt 2>&1; echo "netkey new: $? $(tail -1 netkey-new.txt)"
cmp -s k-old.kc k-new.kc && echo "netkey: the same collection" || echo "netkey: DIFFERENT collections"
rm -f k-old.kc k-new.kc
export NETKEY=$KEY NET=1
VMM_CORE=/usr/bin/true FOREGROUND=1 "$B/direct-boot.sh" base/disk.img vm-prep > /dev/null 2>&1
for r in 1 2 3; do
  if ((r % 2)); then pair="old new"; else pair="new old"; fi
  for v in $pair; do
    k=$v$r; guard
    case $v in new) core=$PWD/new/vmm/hv/build/uvm-vmm-core;; *) core=;; esac
    VMM_CORE=$core boot "$k" "$B/uvm-start" base/disk.img "vm-$k"
    grep -a "^kcboot:" "vm-$k/vmm.err" | grep -v "prepared kernel\|ready" | sort > "kc-$k.txt"
    down "$k"
  done
done
for r in 1 2 3; do diff kc-old$r.txt kc-new$r.txt > /dev/null && echo "kcboot lines $r: the same" || { echo "kcboot lines $r differ:"; diff kc-old$r.txt kc-new$r.txt | head -10; }; done
cat kc-old1.txt | cut -c1-150
