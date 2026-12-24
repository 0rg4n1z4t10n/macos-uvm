# System files stored unpacked in the image against Apple's compressed ones; three interleaved boots each.
make -C "$GITHUB_WORKSPACE/vmm/hv" -j4 > make.log 2>&1 || grep -A3 error make.log | head -40; tail -1 make.log
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
image dyld UNCOMPRESS=System/Library/dyld; cat vm/vm-up.out | grep -a -E "mkrecovery|partition|^/dev"
[ -f vm/ready.json ] && uc exec -- /bin/sh -c 'cat /var/run/uvm-disks.txt; ls -laO /System/Library/dyld'
image all UNCOMPRESS="System/Library/dyld usr/lib bin sbin usr/bin usr/sbin usr/libexec"; grep -a -E "mkrecovery|^/dev" vm/vm-up.out
image plain
boot plain quiet-a BOOT_ARGS=serial=0
for v in b c; do for k in dyld all plain; do boot $k $k-$v; done; boot plain quiet-$v BOOT_ARGS=serial=0; done
