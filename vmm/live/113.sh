#now
pkill -f cmd-112.sh; pkill -f agenttrial.sh; pkill -f vm-up.sh; pkill -f mkrecovery.sh; pkill -f repack.sh; pkill ditto; "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh" > /dev/null 2>&1; sleep 5
sudo umount /tmp/uvm-rsys /tmp/uvm-rpre /tmp/uvm-pack-*/* 2>/dev/null; hdiutil info | awk '/^image-path/ {ok = /\.cdr$|\.new$/} ok && /^\/dev\/disk[0-9]+[ \t]/ {print $1; ok=0}' | while read -r d; do hdiutil detach -force "$d"; done; rm -f rec-*.cdr
# System files stored unpacked in a newly made image against Apple's compressed ones; three interleaved boots each.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
C=/System/Library/dyld/dyld_shared_cache_x86_64
more() { cat vm/vm-up.out | grep -a -E "^repack|^mkrecovery|^/dev|^volume|bless|rror"; grep -a "net: en0" vm/serial.log | cut -c1-200; }
image room UNCOMPRESS=nothing; more; tail -c 1500 vm/serial.log | tail -5
uc exec -- /usr/local/uvm/resident $C $C.01 /usr/lib/dyld /bin/sh /bin/bash /usr/libexec/configd
uc exec -- /bin/sh -c "/usr/local/uvm/resident -l $C" > log/113-hot.txt; uc exec -- /bin/sh -c "/usr/local/uvm/resident -l $C.01" > log/113-hot-01.txt
uc exec --timeout 60 -- /bin/sh -c 'curl -sS -m 15 -o /dev/null https://github.com; ls / > /dev/null; /usr/local/uvm/lookup github.com > /dev/null'; uc exec -- /usr/local/uvm/resident $C $C.01
image dyld UNCOMPRESS=System/Library/dyld; more; uc exec -- /bin/sh -c 'ls -laO /System/Library/dyld'
image all UNCOMPRESS="System/Library/dyld usr/lib bin sbin usr/bin usr/sbin usr/libexec"; more
image plain; grep -a "net: en0" vm/serial.log | cut -c1-200
for v in b c; do for k in dyld all plain room; do boot $k $k-$v; grep -a "net: en0" vm/serial.log | cut -c1-200; done; boot dyld quiet-$v BOOT_ARGS=serial=0; done; boot dyld quiet-a BOOT_ARGS=serial=0
