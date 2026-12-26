# A base that has the journal from the beginning against one that gets it at the first write: starts, the first "writable", a kill.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
pkill -f uvm-vmm-core; none_runs; w=/usr/local/uvm/uvm-init
[ -f base2/boot-uuid ] || { rm -rf base2; JOURNAL=1 WARMLIST=0 "$B/mkbase.sh" base2 > mkbase2.log 2>&1; [ -f base2/boot-uuid ] || { tail -20 mkbase2.log; exit 1; }
  VMM_CORE=/usr/bin/true FOREGROUND=1 "$B/direct-boot.sh" base2/disk.img vm-prep2 > /dev/null 2>&1; }
for i in 1 2 3 4 5 6 7 8; do for b in base base2; do k=bc-$b; rm -rf vm-$k; boot $k "$B/uvm-start" $b/disk.img vm-$k | grep ROW | cut -c1-240
  guest $k "[ $i != 1 ] || mount | head -1; time $w writable /usr/local/n; mount | head -1; $w writable /usr/local/m" 2>&1 | grep -v "user\|sys\|^$" | tr '\n' ' '; echo
  "$B/direct-boot.sh" --stop vm-$k > /dev/null 2>&1; none_runs; done; done
rm -rf vm-$k; boot $k "$B/uvm-start" base2/disk.img vm-$k | grep ROW | cut -c1-40
for i in 1 2 3; do (guest $k "$w writable /usr/local; mkdir -p /usr/local/n$i; cd /usr/local/n$i; for f in \$(seq 200); do echo \$f > kept\$f; done; sync; (dd if=/dev/zero of=big bs=1m count=300 2> /dev/null) & (while :; do sync; sleep 0.2; done) & for f in \$(seq 90000); do echo \$f > f\$f; done" > /dev/null 2>&1) &
  sleep "$((i + 4))"; pkill -9 -f uvm-vmm-core; none_runs; wait; boot $k "$B/uvm-start" base2/disk.img vm-$k | grep ROW | cut -c1-40
  guest $k "mount | head -1; /sbin/fsck_hfs -fn /dev/rdisk0s1 2>&1 | tail -2; cat /usr/local/n*/kept* | wc -l" 2>&1; done
"$B/direct-boot.sh" --stop vm-$k > /dev/null 2>&1; none_runs
