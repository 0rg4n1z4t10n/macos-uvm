# Everything from the trace's list together (all: smaller table, 512 MB of page structs, 256 KB read ahead, small reads at once, late structs by
# a thread that gives way), and with the pages used ahead by 1, 2 or 3 of the waiting processors: in 500 three of them together used pages hardly
# faster than one alone, and each of the first processor's took three times as long.
ls "$OUT"/log/504-lost*.log > /dev/null 2>&1 && { echo "a Mac was lost in this script before"; exit 0; }
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; hfs_disk && build || exit 1
TURN=d; lists all; turns 3 full all ahead+all ahead2+all ahead1+all; grep -h "ahead: " "$main"/log/vmm-ahead*-d*.txt; cat log/rows.txt
