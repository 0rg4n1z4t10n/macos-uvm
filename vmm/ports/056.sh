# The system disk with a journal: what enabling it costs, then kills while the VM writes, then a shutdown.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
pkill -f uvm-vmm-core; none_runs; w=/usr/local/uvm/uvm-init; k=ap; rm -rf vm-$k; i=0
g() { guest $k "$@" 2>&1; }
up() { boot $k "$B/uvm-start" base/disk.img vm-$k | grep ROW | cut -c1-40; tr ' ' '\n' < vm-$k/marks.txt | grep -A1 "^data\|^checked\|^damaged\|^mounted" | tr '\n' ' '; echo
  grep -a "another process" vm-$k/vmm.err | cut -c1-150
  [ -s vm-$k/ready.json ] || { echo "DIDN'T START"; grep -v msr vm-$k/vmm.err | tail -12 | cut -c1-200; tail -c 1500 vm-$k/serial.log; cp vm-$k/vmm.err log/vmm-lost$i.err; pkill -9 -f uvm-vmm-core; none_runs; }
  g "cat /var/run/uvm-fsck.txt; mount | head -1" | grep -v "No such"; }
whole='perl -e "open F, q(/dev/rdisk0s1); sysread F, \$b, 4096; print unpack(q(H32), substr(\$b, 1024)), qq(\\n)"; /sbin/fsck_hfs -fn /dev/rdisk0s1 2>&1 | tail -8'
up; g "ls -R /usr /System/Library/LaunchDaemons | md5" > first.txt; cat first.txt
g "time $w writable /usr/local; mount | head -1; ls -laO / | grep journal; ls -R /usr /System/Library/LaunchDaemons | md5" | grep -v "^user\|^sys\|^$"
for i in 1 2 3 4 5; do
  g "$w writable /usr/local; mkdir -p /usr/local/n$i; cd /usr/local/n$i; for f in \$(seq 200); do echo \$f > kept\$f; done; sync"
  (guest $k "cd /usr/local/n$i; (dd if=/dev/zero of=big bs=1m count=900 2> /dev/null) & (while :; do cp -R /usr/share/zoneinfo z; rm -r z; done) & for i in \$(seq 90000); do echo \$i > f\$i; done" > /dev/null 2>&1) &
  sleep "$(python3 -c 'import random; print(round(random.uniform(1, 7), 1))')"; pkill -9 -f uvm-vmm-core; none_runs; wait
  up; g "$whole; cat /usr/local/n*/kept* | wc -l; ls /usr/local/n$i | wc -l; $w writable /usr/local && echo x > /usr/local/after && mount | head -1; rm -rf /usr/local/n$i/f* /usr/local/n$i/big /usr/local/n$i/z; sync"; done
g "echo last > /usr/local/last"; python3 - "vm-$k/vsock/connect" <<'P'
import json, socket, struct, sys
s = socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); m = json.dumps({"op": "shutdown"}).encode()
s.sendall(b"%08x.%08x\n" % (3, 7070) + b"\1" + struct.pack(">I", len(m)) + m); s.settimeout(5); print(s.recv(100))
P
none_runs; pgrep -f uvm-vmm-core > /dev/null && { sleep 5; "$B/direct-boot.sh" --stop vm-$k > /dev/null 2>&1; none_runs; }
echo "after a shutdown"; up; g "cat /usr/local/last; $whole; ls -R /usr /System/Library/LaunchDaemons | sed '/^.usr.local/,/^\$/d' | md5"
"$B/direct-boot.sh" --stop vm-$k > /dev/null 2>&1; none_runs
