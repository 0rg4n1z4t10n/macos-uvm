# The two smaller tables (page structs for 512 or 256 MB) one by one on top of the full set, and 2048 disk buffers instead of 21,000. Few starts for each script,
# since a lost Mac takes the running script with it.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
TURN=b turns 2 full hash low low256 buf; cat log/rows.txt
