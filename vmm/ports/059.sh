# What fsck_hfs does to the system disk of a VM that was killed while it wrote, and what the disk says of itself.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
pkill -f uvm-vmm-core; gone; k=as; rm -rf vm-$k
g() { guest $k "$@" 2>&1; }
up() { boot $k "$B/uvm-start" base/disk.img vm-$k | grep ROW | cut -c1-40; tr ' ' '\n' < vm-$k/marks.txt | grep -A1 "^data\|^checked\|^mounted" | tr '\n' ' '; echo; }
head='perl -e "open F, q(/dev/rdisk0s1); sysread F, \$b, 4096; print unpack(q(H32), substr(\$b, 1024)), qq(\\n)"'
up; g "$head"
for i in 1 2; do
  (guest $k "/usr/local/uvm/uvm-init writable /usr/local; mkdir -p /usr/local/n$i; cd /usr/local/n$i; for i in \$(seq 90000); do echo \$i > f\$i; done" > /dev/null 2>&1) &
  sleep 4; pkill -9 -f uvm-vmm-core; gone; wait; cp -c vm-$k/disk.writes kept$i 2> /dev/null; ls -ls kept$i | cut -c1-60
  MORE_BOOT_ARGS=uvm.check=0 up; g "$head; time /sbin/fsck_hfs -fn /dev/rdisk0s1; echo status \$?; time /sbin/fsck_hfs -fy /dev/rdisk0s1; echo status \$?; $head; /sbin/fsck_hfs -fn /dev/rdisk0s1; echo status \$?" | grep -v "^user\|^sys\|^$" | head -60
done
"$B/direct-boot.sh" --stop vm-$k > /dev/null 2>&1; gone
tail -5 vm-ap/vmm.err | cut -c1-150; ls -l vm-ap | cut -c1-100
