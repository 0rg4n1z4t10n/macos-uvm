# 508 for one more round. Then file names (names): nbuf=2048 leaves the kernel fewer buffers for the catalog of the HFS+ disk; it makes more when kern.maxnbuf grows, which
# process 1 could do once the VM is up (raised). How long do two walks over the whole disk take with 16,384, with 2,048, and with 2,048 raised afterwards?
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
TURN=d turns 1 low256 buf full low hash
walk='for i in 1 2; do ( time find / -xdev -ls | wc -l ) 2>&1 | grep -v user; done; /usr/sbin/sysctl kern.maxnbuf'
export AFTER=200; for i in 1 2; do FIRSTCMD=$walk try full names$i; FIRSTCMD=$walk try buf names$i; FIRSTCMD="/usr/sbin/sysctl kern.maxnbuf=16384; $walk" try buf raised$i; done; cat log/rows.txt
