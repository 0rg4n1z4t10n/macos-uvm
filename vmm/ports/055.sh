# A VM that is killed while it writes to its system disk, and one that is shut down.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
pkill -f uvm-vmm-core; gone; w=/usr/local/uvm/uvm-init; k=ap; rm -rf vm-$k
g() { guest $k "$@" 2>&1; }
up() { boot $k "$B/uvm-start" base/disk.img vm-$k | grep ROW | cut -c1-40; tr ' ' '\n' < vm-$k/marks.txt | grep -A1 "^data\|^checked\|^damaged\|^mounted" | tr '\n' ' '; echo
  [ -s vm-$k/ready.json ] || { echo "DIDN'T START"; grep -v msr vm-$k/vmm.err | tail -12 | cut -c1-200; tail -c 1500 vm-$k/serial.log; cp vm-$k/vmm.err log/vmm-lost$i.err; pkill -9 -f uvm-vmm-core; gone; }
  g "tail -4 /var/run/uvm-fsck.txt; mount | head -1" | grep -v "No such"; }
up; g "ls -R /usr /System/Library/LaunchDaemons | md5; cat /System/Library/dyld/* | md5" > first.txt; cat first.txt
for i in 1 2 3 4; do
  g "$w writable /usr/local; mkdir -p /usr/local/n$i; cd /usr/local/n$i; echo before-$i > kept; sync"
  (guest $k "cd /usr/local/n$i; (dd if=/dev/zero of=big bs=1m count=900 2> /dev/null) & (while :; do cp -R /usr/share/zoneinfo z; rm -r z; done) & for i in \$(seq 90000); do echo \$i > f\$i; done" > /dev/null 2>&1) &
  sleep "$(python3 -c 'import random; print(random.uniform(1, 9))')"; pkill -9 -f uvm-vmm-core; gone; wait
  up; g "fsck_hfs -fn /dev/rdisk0s1 2>&1 | tail -7; cat /usr/local/n*/kept | tr '\n' ' '; ls /usr/local/n$i | wc -l; $w writable /usr/local && echo x > /usr/local/after && cat /usr/local/after"
  g "rm -rf /usr/local/n$i/f* /usr/local/n$i/big /usr/local/n$i/z; sync"
  g "ls -R /usr /System/Library/LaunchDaemons | sed '/^.usr.local/,/^\$/d' | md5" ; done
g "echo last > /usr/local/last"; python3 - "vm-$k/vsock/connect" <<'P'
import json, socket, struct, sys
s = socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); m = json.dumps({"op": "shutdown"}).encode()
s.sendall(b"%08x.%08x\n" % (3, 7070) + b"\1" + struct.pack(">I", len(m)) + m); s.settimeout(5); print(s.recv(100))
P
gone; pgrep -f uvm-vmm-core > /dev/null && { sleep 5; "$B/direct-boot.sh" --stop vm-$k > /dev/null 2>&1; gone; }
echo "after a shutdown"; up; g "cat /usr/local/last"
g "cat /System/Library/dyld/* | md5; df -h / | tail -1; time dd if=/dev/zero of=/usr/local/w bs=1m count=300 2>&1 | tail -1; time sync; time cat /usr/local/w | md5" | grep -v "^$\|user\|sys"; ls -ls vm-$k/disk.writes | cut -c1-60
"$B/direct-boot.sh" --stop vm-$k > /dev/null 2>&1; gone
