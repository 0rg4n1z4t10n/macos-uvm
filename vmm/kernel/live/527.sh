# UVM_VMM_LAZY_TIMER goes off on time (519). What does it save on top of the new default?
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
export EXTRA=+nest; TURN=z turns 5 new+ready new+ready+lazy; grep -h "kcboot: the timer" "$main"/log/vmm-new+ready+lazy-z1.txt; cat log/rows.txt
