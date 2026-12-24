# The rest of the page structs beside process 1 (now), 5 s later (full), by a thread of their own that gives way to programs (thread),
# and all of them at the start, without delay_above_gb (nodelay). The lines called AFTER have mlock at the first command, the first name
# lookup, when mlock of 1 MB and of 100 MB starts to work, the kernel's limit, and 1.2 GB for one program.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
export MEMNOW=1200 AFTER=240; TURN=m turns 1 now+nodelay now thread full; unset MEMNOW AFTER
TURN=c turns 3 full now thread; grep -h "kcboot: the remaining\|as usual" "$main"/log/vmm-*-c1.txt; cat log/rows.txt
