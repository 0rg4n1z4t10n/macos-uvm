# 055 again with a `sync` every 0.2 s, so that the kill comes while the disk is written to. How much had arrived shows in f.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
pkill -f uvm-vmm-core; none_runs; k=ax; rm -rf vm-$k empty work*; mkdir empty
hdiutil create -quiet -fs JHFS+ -volname Work -size 16g -layout GPTSPUD -format UDTO -srcfolder empty work && mv work.cdr work.img || exit 1
g() { guest $k "$@" 2>&1; }
up() { DISKS=$PWD/work.img boot $k "$B/uvm-start" base/disk.img vm-$k | grep ROW | cut -c1-40
  grep -a "another process\|Could not\|disk" vm-$k/vmm.err | grep -v PUNCHHOLE | head -3 | cut -c1-150; [ -s vm-$k/ready.json ] || { echo "DIDN'T START"; tail -5 vm-$k/vmm.err | cut -c1-150; }
  g "for i in \$(seq 100); do [ -d /Volumes/Work ] && break; sleep 0.1; done; mount | grep Work; grep -h unmounted /var/log/uvm* /var/run/uvm* 2> /dev/null"; }
up
for i in 1 2 3 4 5; do
  g "mkdir -p /Volumes/Work/n$i; cd /Volumes/Work/n$i; for f in \$(seq 200); do echo \$f > kept\$f; done; sync"
  (guest $k "cd /Volumes/Work/n$i; (dd if=/dev/zero of=big bs=1m count=900 2> /dev/null) & (while :; do cp -R /usr/share/zoneinfo z; rm -r z; done) & (while :; do sync; sleep 0.2; done) & for f in \$(seq 90000); do echo \$f > f\$f; done" > /dev/null 2>&1) &
  sleep "$(python3 -c 'import random; print(round(random.uniform(1, 7), 1))')"; pkill -9 -f uvm-vmm-core; none_runs; wait
  up; g "cd /Volumes/Work; cat n*/kept* | wc -l; ls n$i | wc -l; ls -l n$i/big | cut -c20-60; d=\$(df . | tail -1 | cut -d' ' -f1); cd /; umount /Volumes/Work && /sbin/fsck_hfs -fn \$d 2>&1 | tail -3; echo status \$?; mount_hfs \$d /Volumes/Work && rm -rf /Volumes/Work/n$i/f* /Volumes/Work/n$i/big /Volumes/Work/n$i/z; ls /Volumes/Work/n$i | wc -l"
done
"$B/direct-boot.sh" --stop vm-$k > /dev/null 2>&1; none_runs; rm -f work.img
