# What is left of a start with 2 MB blocks (fast): the VMM's samples and the guest's trace.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
KIND=prof try fast p; KIND=kt try fast k; cat log/rows.txt
