# 508 for two more rounds.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
TURN=d turns 2 low256 buf full low hash; cat log/rows.txt
