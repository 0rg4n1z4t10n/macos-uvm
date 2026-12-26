#now
# System files stored unpacked in the image against Apple's compressed ones; three interleaved boots each. (109 can't grow the image, so its plain and quiet boots go on in between: it ends here.)
while ! grep -q "^ROW quiet-b" log/109.log && pgrep -f cmd-109.sh > /dev/null; do sleep 1; done
pkill -f cmd-109.sh; pkill -f agenttrial.sh; pkill -f vm-up.sh; "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh" > /dev/null 2>&1; rm -f rec-dyld.cdr rec-all.cdr
make -C "$GITHUB_WORKSPACE/vmm/hv" -j4 > make.log 2>&1 || grep -A3 error make.log | head -40; tail -1 make.log
make -C "$GITHUB_WORKSPACE/vmm/guest" 2>&1 | grep -i -E "error|warning"
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
image dyld UNCOMPRESS=System/Library/dyld; cat vm/vm-up.out | grep -a -E "mkrecovery|partition|^/dev"
[ -f vm/ready.json ] && uc exec -- /bin/sh -c 'cat /var/run/uvm-disks.txt; ls -laO /System/Library/dyld'; grep -a "net: en0" vm/serial.log
image all UNCOMPRESS="System/Library/dyld usr/lib bin sbin usr/bin usr/sbin usr/libexec"; grep -a -E "mkrecovery|^/dev" vm/vm-up.out; grep -a "net: en0" vm/serial.log
image plain
C=/System/Library/dyld/dyld_shared_cache_x86_64
uc exec -- /usr/local/uvm/resident $C $C.01 /usr/lib/dyld /usr/lib/libobjc-trampolines.dylib /bin/sh /bin/bash /usr/libexec/configd
uc exec -- /bin/sh -c "/usr/local/uvm/resident -l $C" > log/110-hot-agent.txt; uc exec -- /bin/sh -c "/usr/local/uvm/resident -l $C.01" > log/110-hot-agent-01.txt
uc exec --timeout 60 -- /bin/sh -c 'curl -sS -m 15 -o /dev/null https://github.com; ls /; /usr/local/uvm/lookup github.com > /dev/null'; uc exec -- /usr/local/uvm/resident $C $C.01
for v in b c; do for k in dyld all plain; do boot $k $k-$v; grep -a "net: en0" vm/serial.log; done; boot dyld quiet-$v BOOT_ARGS=serial=0; done; boot dyld quiet-a BOOT_ARGS=serial=0
