# Two more rounds of 500, then the rest of the page structs beside process 1 (now) against 5 s later (full).
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; hfs_disk || exit 1
TURN=b turns 2 full hash low more; TURN=c turns 2 full now; cat log/rows.txt
