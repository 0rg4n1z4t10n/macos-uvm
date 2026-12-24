# UVM_VMM_LAZY_TIMER goes off on time (519). What does it save?
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
TURN=z turns 5 best best+lazy; grep -h "kcboot: the timer" "$main"/log/vmm-best+lazy-z1.txt; cat log/rows.txt
