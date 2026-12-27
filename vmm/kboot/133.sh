# 131 again where it told nothing: the reads side by side (131.patch) against today, now with a core of its own (131 copied vmm/hv alone,
# which doesn't build, and so compared today's core with itself); the shared-folder start twice more (s1 took 13.3 s on 26); and on 26 a
# two-part base, whose start says where the change to the shared region fails. Spotlight is turned off and the Mac left to calm down first.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; git -C "$W" log --oneline -1 | cut -c1-80; sw_vers -productVersion; build || exit 1
cc -O2 -Wall -Wextra -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c" || exit 1
rm -rf wb && mkdir wb && cp -R "$W/vmm" wb/ && rm -rf wb/vmm/hv/build && (cd wb && patch -p1 -s < "$W/vmm/kboot/131.patch") &&
  make -C wb/vmm/hv -j"$(sysctl -n hw.ncpu)" > make-b.log 2>&1 && core_b=$PWD/wb/vmm/hv/build/uvm-vmm-core || { echo "no reads-side-by-side core"; tail -5 make-b.log; }
cmp -s "${core_b:-/dev/null}" "$W/vmm/hv/build/uvm-vmm-core" && { echo "core b is today's core"; core_b=; }
sudo mdutil -a -i off > /dev/null 2>&1
for i in $(seq 30); do l=$(sysctl -n vm.loadavg | awk '{print $2}'); awk -v l="$l" 'BEGIN {exit !(l < 1.5)}' && break; sleep 5; done; echo "load $l after $((i * 5)) s"
guard
"$B/get-basesystem.sh"
export LIMIT=70
"$B/mkbase.sh" base > mkbase.log 2>&1; grep -a "made in" mkbase.log | cut -c1-80; [ -f base/disk.img ] || { tail -20 mkbase.log; exit 1; }
grep -o '"cache_hashes": "[a-z]*"' base/image.json
mkdir -p share && echo from-host > share/in.txt
for r in 1 2; do
  guard; boot "d$r" "$B/uvm-start" base/disk.img "vm-d$r"; down "d$r"
  guard; SHARES="w=$PWD/share" boot "s$r" "$B/uvm-start" base/disk.img "vm-s$r"
  guest "s$r" 'mkdir -p /private/tmp/w && mount_virtiofs w /private/tmp/w && cat /private/tmp/w/in.txt' 2>&1 | sed "s/^/GUEST s$r /"; down "s$r"
done
for r in 1 2 3; do
  for kind in cold warm; do
    if ((r % 2)); then pair="a b"; else pair="b a"; fi
    for v in $pair; do
      [ $v = a ] || [ -n "${core_b:-}" ] || continue
      guard
      if [ $v = b ]; then export VMM_CORE=$core_b; else unset VMM_CORE; fi
      [ $kind = cold ] && { sync; sudo purge; }
      boot "$kind-$v$r" "$B/uvm-start" base/disk.img "vm-$kind-$v$r"; VMM_CORE=${VMM_CORE:-} down "$kind-$v$r"
    done
  done
done
unset VMM_CORE
grep '^ROW \(cold\|warm\)' log/rows.txt | awk '{split($2, t, "-"); k = t[1] "-" substr(t[2], 1, 1); s[k] = s[k] " " $4} END {for (k in s) print "first command", k ":" s[k]}' | sort
if [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ]; then
  CACHE_HASHES=later "$B/mkbase.sh" base2 > mkbase2.log 2>&1; grep -o '"cache_hashes": "[a-z]*"' base2/image.json
  guard; boot p1 "$B/uvm-start" base2/disk.img vm-p1; grep -a "kcboot: _vm\|commands wait\|signature" vm-p1/vmm.err | sed 's/^/p1 /'; down p1
fi
stop
