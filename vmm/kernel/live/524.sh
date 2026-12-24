# The product's set against everything new that works: cut (521: 3.54 s in the middle against 3.99 on a slow Mac) with the kept kernel, on another Mac.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
try cut+ready d0; TURN=d turns 5 best cut+ready; grep -h "ready from" "$main"/log/vmm-cut+ready-d*.txt | sort | uniq -c; cat log/rows.txt
