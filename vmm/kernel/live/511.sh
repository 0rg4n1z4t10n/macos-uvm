# What the smaller tables cost a long job. n1 and n2: two walks over the whole disk with 16,384 disk buffers and with 2,048; r: with 2,048 and kern.maxnbuf raised afterwards, which
# process 1 could do. A file of 200 MB read five times from memory, with all page buckets and with an eighth (hash).
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
export AFTER=200
walk='for i in 1 2; do ( time find / -xdev -ls | wc -l ) 2>&1 | grep -v user; done; /usr/sbin/sysctl kern.maxnbuf'
read='dd if=/dev/zero of=/private/tmp/x bs=1m count=200 2>&1; for i in 1 2 3 4 5; do dd if=/private/tmp/x of=/dev/null bs=1m 2>&1 | grep bytes; done'
for i in 1 2; do FIRSTCMD="$walk; $read" try full n$i; FIRSTCMD=$walk try buf n$i; FIRSTCMD="/usr/sbin/sysctl kern.maxnbuf=16384; $walk" try buf r$i; FIRSTCMD=$read try hash n$i; done; cat log/rows.txt
