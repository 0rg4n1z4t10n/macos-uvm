# The system volume as a snapshot, for launchd on demand: does the kernel root from it, and what do programs cost after the hand-over.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS="System/Library/dyld usr/lib/dyld" NETKEY=$KEY KCBOOT=1 BOOT_ARGS=serial=0
t() { uc --wait 20 exec -- /bin/sh -c 'mount | head -1; sysctl kern.dyld_system_flags; for i in 1 2 3 4 5 6; do perl -MTime::HiRes=time -e "\$t = time; system(\"/usr/bin/true\") for 1 .. 20; printf \"%.1f ms \", (time - \$t) * 50"; done; echo "for /usr/bin/true"; ps ax -o pid,ppid,etime,command | tail -12'; }
for s in "" 1; do
  image "snap$s" SNAPROOT=$s JOB="agent net dns" TRIM=1 KEEP='^com\.apple\.MobileFileIntegrity$'; grep -a -i -A3 "snapshot\|bless" vm/vm-up.out | head -12
  t; uc exec --timeout 10 -- /bin/kill -USR1 1; sleep 12; echo "== after the hand-over"; t
done
