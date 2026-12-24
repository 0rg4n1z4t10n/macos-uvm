# Process 1 without dyld, and no search for replaced libraries in the programs after it: kern.dyld_system_flags, boots, commands.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS="System/Library/dyld usr/lib/dyld" NETKEY=$KEY KCBOOT=1 BOOT_ARGS=serial=0
t() { uc exec -- /bin/sh -c 'sysctl kern.dyld_system_flags; csrutil status; ps ax -o pid,ppid,command | head -12; for i in 1 2 3 4 5 6; do perl -MTime::HiRes=time -e "\$t = time; system(\"/usr/bin/true\") for 1 .. 20; printf \"%.1f ms \", (time - \$t) * 50"; done; echo "for /usr/bin/true"; for i in 1 2 3; do perl -MTime::HiRes=time -e "\$t = time; system(\"/usr/local/uvm/uvm-init 2> /dev/null\") for 1 .. 20; printf \"%.1f ms \", (time - \$t) * 50"; done; echo "for uvm-init"'; }
image dynamic PID1=uvm-init; t
image static; tail -4 vm/serial.log | cut -c1-200; t; uc exec -- /usr/sbin/sysctl -w kern.dyld_system_flags=1
for i in 1 2; do boot dynamic dynamic-$i PID1=uvm-init; boot static static-$i; done
