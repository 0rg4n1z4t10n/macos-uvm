# The product's set against everything new that works: cut (521: 3.54 s in the middle against 3.99 on a slow Mac) with the kept kernel, on another Mac.
# nest: no page tables for the last GB of the library cache's region. nortc: the driver of the clock stays out altogether, since nothing waits for it any more and
# process 1 sets the time. low256: 256 MB of page structs at the start instead of 512. Each is counted first, and takes part in the rounds (new) if its start works.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
export FIRSTCMD='date -u; /usr/sbin/sysctl kern.boottime'
python3 - hfs/disk.img << 'P'
import struct, sys
f = open(sys.argv[1], "rb"); at = 0
while True:
    block = f.read(1 << 24)
    if not block: break
    n = block.find(b"dyld_v1  x86_64")
    while n >= 0:
        if n % 4096 == 0 and n + 0x100 <= len(block):
            print("CACHE region at %#x size %#x, largest slide %#x" % struct.unpack_from("<3Q", block, n + 0xe0))
        n = block.find(b"dyld_v1  x86_64", n + 1)
P
export EXTRA=''; add=''; for p in nest nortc low256; do pages "cut+$p"; grep -q "^ROW hfs-cut+$p-p *[0-9]" log/rows.txt && add+=+$p; done; date -u; EXTRA=$add; echo "new is cut$EXTRA"
grep -h "library cache's region" "$main/log/vmm-cut+nest-p.txt"; try new+ready d0; TURN=d turns 5 best cut new+ready
grep -h "ready from" "$main"/log/vmm-new+ready-d*.txt | sort | uniq -c; cat log/rows.txt
