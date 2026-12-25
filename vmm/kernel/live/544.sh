# What is left of a start with 2 MB pages from the holding process: the VMM's samples and the guest's trace.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
keeper 1024; KIND=prof try new+kept p; KIND=kt try new+kept k; keeper 0; cat log/rows.txt
