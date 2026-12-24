# A quarter of the page buckets instead of an eighth: with an eighth, a file in memory is read half as fast (511). Its time in the whole set (hash4 comes last, so it counts), and the reads.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
read='dd if=/dev/zero of=/private/tmp/x bs=1m count=200 2>&1; for i in 1 2 3 4 5 6 7 8; do dd if=/private/tmp/x of=/dev/null bs=1m 2>&1 | grep bytes; done'
export AFTER=60 FIRSTCMD=$read; TURN=h turns 2 full hash4 hash; unset AFTER FIRSTCMD
TURN=i turns 3 most+link most+link+hash4; cat log/rows.txt
