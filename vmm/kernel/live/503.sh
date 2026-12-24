# The rest of the page structs beside process 1 (now), 5 s later (full), and by a thread of their own
# that gives way to programs (thread). The lines called AFTER have the first name lookup.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; hfs_disk || exit 1
TURN=c turns 2 full now thread; grep -h "kcboot: the remaining\|as usual" "$main"/log/vmm-*-c1.txt; cat log/rows.txt
