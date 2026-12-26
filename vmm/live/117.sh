#now
"$GITHUB_WORKSPACE/vmm/ci/stoplive.sh" 117; rm -f rec-*.cdr
# The same as 116, with an APFS driver for OpenCore and files really unpacked.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
C=/System/Library/dyld/dyld_shared_cache_x86_64
more() { cat vm/vm-up.out | grep -a -E "^repack|^mkrecovery|^/dev|^volume|bless|rror"; grep -a "net: en0" vm/serial.log | cut -c1-200; }
image room UNCOMPRESS=nothing; more; tail -c 1500 vm/serial.log | tail -5; head -3 vm/vm-up.out; ls -la vm/apfs.efi vm/ocdir/EFI/OC/Drivers
uc exec -- /usr/local/uvm/resident $C $C.01 /usr/lib/dyld /bin/sh /bin/bash /usr/libexec/configd
uc exec -- /bin/sh -c "/usr/local/uvm/resident -l $C" > log/117-hot.txt; uc exec -- /bin/sh -c "/usr/local/uvm/resident -l $C.01" > log/117-hot-01.txt
uc exec --timeout 60 -- /bin/sh -c 'curl -sS -m 15 -o /dev/null https://github.com; ls / > /dev/null; /usr/local/uvm/lookup github.com > /dev/null'; uc exec -- /usr/local/uvm/resident $C $C.01
image dyld UNCOMPRESS=System/Library/dyld; more; uc exec -- /bin/sh -c 'ls -laO /System/Library/dyld'
image all UNCOMPRESS="System/Library/dyld usr/lib bin sbin usr/bin usr/sbin usr/libexec"; more
image plain; grep -a "net: en0" vm/serial.log | cut -c1-200
for v in b c; do for k in dyld all plain room; do boot $k $k-$v; grep -a "net: en0" vm/serial.log | cut -c1-200; done; boot dyld quiet-$v BOOT_ARGS=serial=0; done; boot dyld quiet-a BOOT_ARGS=serial=0
