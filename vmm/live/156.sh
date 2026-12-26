# Process 1 without dyld, and no search for replaced libraries in the programs after it: kern.dyld_flags, boots, commands.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS="System/Library/dyld usr/lib/dyld" NETKEY=$KEY KCBOOT=1 BOOT_ARGS=serial=0
t() { uc exec -- /bin/bash -c 'x() { TIMEFORMAT=%R; time (for k in 1 2 3 4 5 6 7 8 9 10; do $1 > /dev/null 2>&1; done) }; exec 2>&1; sysctl kern.dyld_flags; csrutil status; ps ax -o pid,ppid,command | head -12; for i in 1 2 3 4 5 6; do x "/usr/bin/true"; done; echo "for /usr/bin/true"; for i in 1 2 3; do x "/usr/local/uvm/uvm-init"; done; echo "for uvm-init"'; }
image dynamic PID1=uvm-init; t; echo "== with the search"; uc exec -- /usr/sbin/sysctl -w kern.dyld_flags=$(((1 << 35) + 1)); t
image static; tail -4 vm/serial.log | cut -c1-200; t
for i in 1 2; do boot dynamic dynamic-$i PID1=uvm-init; boot static static-$i; done
