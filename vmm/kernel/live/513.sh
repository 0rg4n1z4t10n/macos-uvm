# Where the time of the best set goes (most+link): the kernel's own trace, then with the VMM's samples. In 510 the sampled start ended by itself: a page fault of the guest's hit
# a thread of the VMM, which now goes on after it (guests_fault() in hyperkit.c). Then two rounds of times, to know what kind of Mac this is.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
KIND=kt try most+link t; KIND=prof try most+link p; TURN=e turns 2 full most+link; cat log/rows.txt
