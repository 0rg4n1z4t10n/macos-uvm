# Disk reads up to 128 KB are answered in the processor's own exit instead of by the VMM's disk thread (UVM_VMM_READ_NOW): in the trace
# a program waits for some 270 of them, one after the other, 0.5 to 0.6 ms each for the VMM's part.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
turns 3 full here; cat log/rows.txt
