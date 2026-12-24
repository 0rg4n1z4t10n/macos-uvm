# The product's set against everything new that works: cut (521: 3.54 s in the middle against 3.99 on a slow Mac) with the kept kernel, on another Mac.
# nortc: the driver of the clock stays out altogether, since nothing waits for it any more and process 1 sets the time.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
export FIRSTCMD='date -u; /usr/sbin/sysctl kern.boottime'
try cut+ready d0; try cut+ready+nortc d0; date -u; sets=(best cut+ready); [ -s vm-hfs-cut+ready+nortc-d0/ready.json ] || grep -q "^ROW hfs-cut+ready+nortc-d0 *[0-9]" log/rows.txt && sets+=(cut+ready+nortc)
TURN=d turns 5 "${sets[@]}"; grep -h "ready from" "$main"/log/vmm-cut+ready-d*.txt | sort | uniq -c; cat log/rows.txt
