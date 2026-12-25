# The last script of a session: does it help that one waiting processor uses the pages first (ahead1), on a slow Mac too? A Mac was lost at a start
# with two of them, so nothing comes after this, and everything else is saved before.
ls "$OUT"/log/532-lost*.log > /dev/null 2>&1 && { echo "a Mac was lost in this script before"; exit 0; }
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
export EXTRA=+nest TURN=o; lists new+ready; turns 6 new+ready ahead1+new+ready; grep -h "ahead: " "$main"/log/vmm-ahead*-o*.txt; cat log/rows.txt
