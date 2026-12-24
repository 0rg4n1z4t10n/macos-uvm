# Process 1 with and without dyld, more boots in turn, up to a web answer.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS="System/Library/dyld usr/lib/dyld" KCBOOT=1
[ -f rec-dynamic.cdr ] || image dynamic PID1=uvm-init NETKEY=$KEY BOOT_ARGS=serial=0; image static NETKEY=$KEY BOOT_ARGS=serial=0
for i in 6 7 8; do web dynamic dynamic-$i PID1=uvm-init; web static static-$i; done
