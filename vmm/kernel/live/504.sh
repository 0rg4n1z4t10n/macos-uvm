# Everything from the trace's list together (all, see trace.sh), against the full set. Without pages used ahead (UVM_VMM_AHEAD): a Mac was lost
# right after a start with it, so that waits for a decision.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; hfs_disk && build || exit 1
TURN=d turns 3 full all; cat log/rows.txt
