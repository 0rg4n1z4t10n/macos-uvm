# On top of the full set, untraced, taking turns: 256 KB instead of 32 KB read around a page fault, together with one byte
# that leaves out the wait before interrupts between processors (vmm/kernel/linux/MEMORY-SETUP.md on claude/project-thread-iwph1p).
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; hfs_disk && build || exit 1
TURN=b turns 2 full read256; grep -h "kcboot: \(preheat\|wait\)" log/vmm-hfs-read256-b1.err; cat log/rows.txt
