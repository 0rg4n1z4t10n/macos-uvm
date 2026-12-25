#now
# Is the iPhone's start waiting for the disk with iOS? Reads a second in the VM, and how fast the Mac itself reads that disk raw and cached.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
g -t 30 'iostat -d -c 4 -w 4; ls -lT /uvm/root/Library/Developer/CoreSimulator/Devices/*-*-*/data/var/db/lsd; grep -c "I/O error" /var/log/system.log; tail -2 /tmp/bs.txt' &
r=$("$T/runtimedisk.sh"); echo "$r"; iostat -d -c 3 -w 4 "$(basename "${r/rdisk/disk}" | sed 's/s[0-9]*$//')"; wait
t() { python3 - "$1" "$2" <<'P'
import os, sys, time, random
fd = os.open(sys.argv[1], os.O_RDONLY); random.seed(int(sys.argv[2])); size = 18 << 30
t = time.time(); n = 0
while time.time() - t < 4: os.pread(fd, 65536, random.randrange(size // 65536) * 65536); n += 1
s = time.time() - t; print("%s: %d random reads of 64 KB, %.2f ms each, %.0f MB/s" % (sys.argv[1], n, s / n * 1000, n / 16 / s))
P
}
sudo chmod a+r "$r" 2> /dev/null; sudo bash -c "$(declare -f t); t $r 1; t $r 1; t ${r/rdisk/disk} 2; t ${r/rdisk/disk} 2"
hdiutil info | grep -B12 -A6 "iOS_22F77" | grep -E "image-path|image-type|blockcount" ; ls -l /Library/Developer/CoreSimulator/Images 2> /dev/null | head
