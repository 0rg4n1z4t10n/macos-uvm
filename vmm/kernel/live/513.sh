# The product's set (most+link+prod) against the set before (full), with a measure of the Mac before each start (HOST): is this an ordinary Mac or a quick one?
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
TURN=e turns 4 full most+link+prod; cat log/rows.txt
