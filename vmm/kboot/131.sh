# After the merges that follow release 0.0.7 (folders, host files, agent, two parts by default, the versions series), on macOS 15 (kboot) and
# 26 (kboot2): default starts on a base made today (two parts); a shared folder both ways; one start of the host's own files (hostbase.sh live);
# and the Xcode thread's reads side by side (131.patch) against today, cold (purge before) and warm, in turns.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; git -C "$W" log --oneline -1 | cut -c1-80; sw_vers -productVersion; build || exit 1
cc -O2 -Wall -Wextra -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c" || exit 1
rm -rf hvb && cp -R "$W/vmm/hv" hvb && (cd hvb && patch -p3 -s < "$W/vmm/kboot/131.patch") &&
  make -C hvb -j"$(sysctl -n hw.ncpu)" > make-b.log 2>&1 && ls hvb/build/uvm-vmm-core > /dev/null || { echo "no reads-side-by-side core"; tail -5 make-b.log; }
guard
"$B/get-basesystem.sh"
export LIMIT=70
"$B/mkbase.sh" base > mkbase.log 2>&1; grep -a "made in" mkbase.log | cut -c1-80; [ -f base/disk.img ] || { tail -20 mkbase.log; exit 1; }
grep -o '"cache_hashes": "[a-z]*"' base/image.json
for r in 1 2 3; do guard; boot "d$r" "$B/uvm-start" base/disk.img "vm-d$r"; grep -a "commpage\|cache check\|signature\|hold" "vm-d$r/vmm.err" | head -4 | sed "s/^/d$r /"; down "d$r"; done
mkdir -p share && echo from-host > share/in.txt
SHARES="w=$PWD/share" boot s1 "$B/uvm-start" base/disk.img vm-s1
guest s1 'mkdir -p /private/tmp/w && mount_virtiofs w /private/tmp/w && cat /private/tmp/w/in.txt && echo from-guest > /private/tmp/w/out.txt && echo written' 2>&1 | sed 's/^/GUEST s1 /'
echo "host sees: $(cat share/out.txt 2>&1)"; echo changed > share/in.txt
guest s1 'cat /private/tmp/w/in.txt' 2>&1 | sed 's/^/GUEST s1 after the host changed it: /'
down s1
guard
boot h1 "$H/hostbase.sh" live vm-h1; grep -a "kcboot:\|changed since" "vm-h1/vmm.err" | head -3 | sed 's/^/h1 /'; down h1
for r in 1 2 3; do
  for kind in cold warm; do
    if ((r % 2)); then pair="a b"; else pair="b a"; fi
    for v in $pair; do
      guard
      if [ $v = b ]; then [ -x hvb/build/uvm-vmm-core ] || continue; export VMM_CORE=$PWD/hvb/build/uvm-vmm-core; else unset VMM_CORE; fi
      [ $kind = cold ] && { sync; sudo purge; }
      boot "$kind-$v$r" "$B/uvm-start" base/disk.img "vm-$kind-$v$r"; VMM_CORE=${VMM_CORE:-} down "$kind-$v$r"
    done
  done
done
unset VMM_CORE
grep '^ROW \(cold\|warm\)' log/rows.txt | awk '{split($2, t, "-"); k = t[1] "-" substr(t[2], 1, 1); n[k]++; s[k] = s[k] " " $4} END {for (k in n) print "first command", k ":" s[k]}' | sort
stop
