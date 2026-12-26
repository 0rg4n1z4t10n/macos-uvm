# Which files dyld looks for before main(): fs_usage of the host in the guest, on the first run of a program and the second.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS=System/Library/dyld NETKEY=$KEY KCBOOT=1
image trace BOOT_ARGS=serial=0; grep -a "accept\|no room" vm/vm-up.out
uc exec -- /bin/sh -c 'mkdir -p /Volumes/x; mount_tmpfs -s 100000000 /Volumes/x; ls -laO /usr/lib/dyld /sbin/launchd /usr/bin/fs_usage /usr/sbin/dtrace /usr/bin/ktrace'
for f in /usr/bin/fs_usage /usr/sbin/dtrace /usr/bin/ktrace; do uc put "$f" "/Volumes/x/$(basename $f)"; done
uc exec --timeout 50 -- /bin/sh -c 'cd /Volumes/x; chmod 755 *; ./fs_usage -w -f filesys > fs.txt 2>&1 & sleep 6; cd /Volumes/x; /usr/local/uvm/lookup github.com; sleep 1; echo; /usr/local/uvm/lookup github.com; sleep 1; DYLD_PRINT_SEARCHING=1 DYLD_PRINT_LOADERS=1 /usr/bin/true > dyld.txt 2>&1; DYLD_PRINT_SEARCHING=1 DYLD_PRINT_LOADERS=1 /usr/local/uvm/lookup x >> dyld.txt 2>&1; kill -INT %1; sleep 1; wc -l fs.txt dyld.txt'
mkdir -p log; uc get /Volumes/x/fs.txt log/fs_usage.txt; uc get /Volumes/x/dyld.txt log/dyld-print.txt
echo "== fs_usage"; grep -v "uvm-init" log/fs_usage.txt | head -90 | cut -c1-170; echo "== dyld"; head -60 log/dyld-print.txt | cut -c1-170
echo "== dtrace"; uc exec --timeout 25 -- /bin/sh -c '/Volumes/x/dtrace -q -n "syscall::stat64:entry,syscall::open:entry,syscall::openat:entry,syscall::fcntl:entry { printf(\"%s %d %s %s\n\", execname, timestamp/1000, probefunc, probefunc==\"fcntl\" ? \"\" : copyinstr(arg0)); }" -c /usr/bin/true 2>&1 | head -80'
