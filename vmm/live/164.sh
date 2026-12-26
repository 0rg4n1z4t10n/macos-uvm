# The first boot of an image with the static process 1 didn't get ready once in about 10: the same with the serial log, then boots beside uvm-init as process 1.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS="System/Library/dyld usr/lib/dyld" KCBOOT=1
image static NETKEY=$KEY BOOT_ARGS=serial=3
[ -f rec-static.cdr ] || { tail -40 vm/serial.log | cut -c1-200; grep -v "bad offset" vm/vmm.err | tail -5; down; cp -c vm/uvmrec.cdr rec-static.cdr 2>/dev/null; }
[ -f rec-static.cdr ] || image static NETKEY=$KEY BOOT_ARGS=serial=0
[ -f rec-dynamic.cdr ] || image dynamic PID1=uvm-init NETKEY=$KEY BOOT_ARGS=serial=0
for i in 11 12 13 14; do web static static-$i; web dynamic dynamic-$i PID1=uvm-init; done
