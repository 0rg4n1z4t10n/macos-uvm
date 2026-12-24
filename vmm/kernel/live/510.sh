# Where the time of the best set goes: the kernel's own trace, then with the VMM's samples.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
KIND=kt try most+link t; sleep 10; KIND=prof try most+link p; cat log/rows.txt
