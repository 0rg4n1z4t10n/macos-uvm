# The two smaller tables one by one and together on top of the full set, and 2048 disk buffers instead of 21,000.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; hfs_disk && build || exit 1
TURN=b turns 3 full hash low hash+low buf; cat log/rows.txt
