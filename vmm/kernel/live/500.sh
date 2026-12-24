# The trace (497) shows one processor using some 17,000 pages for the first time, one after the other, for most of the start. Here one
# start writes down which (it stays up until the put-off page structs are set up too), and the processors that wait use them first in the starts called ahead. If a Mac is lost in it, it isn't tried again.
ls "$OUT"/log/500-lost*.log > /dev/null 2>&1 && { echo "a Mac was lost in this script before"; exit 0; }
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; hfs_disk || exit 1
HOLD=8 try touched 1; wc -l touched.txt; [ -s touched.txt ] || exit 1; sudo chmod a+r touched.txt; cp touched.txt "$main/log/touched.txt"
sleep 5; turns 3 ahead full; grep -h "ahead" log/vmm-hfs-ahead-*.err; UVM_VMM_AHEAD=$PWD/touched.txt traced ahead-prof prof; cat log/rows.txt
