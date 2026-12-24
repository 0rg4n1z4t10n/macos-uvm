# Where the time of the best set goes (best): the kernel's own trace, then with the VMM's samples. In 510 the sampled start ended by itself: a page fault of the guest's hit
# a thread of the VMM, which now goes on after it (guests_fault() in hyperkit.c).
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
KIND=kt try best t; KIND=prof try best p
