# The smaller table of pages, 512 MB of memory below 4 GB, and both, on top of the full set.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; hfs_disk || exit 1
cp log/vmm-hfs-both-1.err "$main/log/vmm-both-1.txt"; turns 2 full hash low more; grep -h "kcboot: vm_page" log/vmm-hfs-hash-1.err; cat log/rows.txt
