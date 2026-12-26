# UVM_VMM_CLOCK_LATER (clock): the kernel doesn't wait for the driver of the clock, and process 1 sets the time. Without the start's own code to
# give back (kld), that wait is what holds the root disk up. (518 only made the disk image with that process 1.) Is the time right, and what does it save?
# pool: 64 MB for network buffers instead of 96 or 128; a 32nd of it is written at the start. nbuf1: 1,024 disk buffers instead of 2,048. panic: the 1 MB for the state after a
# panic not zeroed. cut: all of them and logs.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
export FIRSTCMD='date -u; /usr/sbin/sysctl kern.boottime'
pages best+clock cut; echo "HOST TIME $(date -u)"; cat log/after-best+clock-p.txt
grep -h "clock's driver\|panic buffer" "$main"/log/vmm-*-p.txt; TURN=c turns 5 best cut; pages best+pool best+nbuf1; cat log/rows.txt
