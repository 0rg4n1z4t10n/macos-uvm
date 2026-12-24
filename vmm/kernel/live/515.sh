# More rounds of 513. Then a quarter of the page buckets instead of an eighth: with an eighth, a file in memory is read half as fast (511).
export OLD_DISK=1; . "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
TURN=w turns 4 best best+old
read='dd if=/dev/zero of=/private/tmp/x bs=1m count=200 2>&1; for i in 1 2 3 4 5 6 7 8; do dd if=/private/tmp/x of=/dev/null bs=1m 2>&1 | grep bytes; done'
export AFTER=60 FIRSTCMD=$read; TURN=h turns 2 best best+hash4; cat log/rows.txt
