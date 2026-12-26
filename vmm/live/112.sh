#now
pkill -f cmd-110.sh; pkill -f cmd-111.sh; pkill -f agenttrial.sh; pkill -f vm-up.sh; pkill -f mkrecovery.sh; "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh" > /dev/null 2>&1; sleep 2
sudo umount /tmp/uvm-rsys /tmp/uvm-rpre 2>/dev/null; hdiutil info | awk '/^image-path/ {ok = /\.cdr$/} ok && /^\/dev\/disk[0-9]+[ \t]/ {print $1; ok=0}' | while read -r d; do hdiutil detach -force "$d"; done; rm -f rec-*.cdr
# System files stored unpacked in a newly made image against Apple's compressed ones; three interleaved boots each.
make -C "$GITHUB_WORKSPACE/vmm/guest" 2>&1 | grep -i -E "error|warning"
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
C=/System/Library/dyld/dyld_shared_cache_x86_64
more() { cat vm/vm-up.out | grep -a -E "^repack|^mkrecovery|^/dev|^volume|bless|rror"; grep -a "net: en0" vm/serial.log | cut -c1-200; }
rm -f grow.cdr; R="$GITHUB_WORKSPACE/vmm/recovery"
image dyld UNCOMPRESS=System/Library/dyld; more; tail -c 1500 vm/serial.log | tail -5
uc exec -- /bin/sh -c 'ls -laO /System/Library/dyld'
image all UNCOMPRESS="System/Library/dyld usr/lib bin sbin usr/bin usr/sbin usr/libexec"; more
image plain; grep -a "net: en0" vm/serial.log
uc exec -- /usr/local/uvm/resident $C $C.01 /usr/lib/dyld /bin/sh /bin/bash /usr/libexec/configd
uc exec -- /bin/sh -c "/usr/local/uvm/resident -l $C" > log/112-hot.txt; uc exec -- /bin/sh -c "/usr/local/uvm/resident -l $C.01" > log/112-hot-01.txt
uc exec --timeout 60 -- /bin/sh -c 'curl -sS -m 15 -o /dev/null https://github.com; ls / > /dev/null; /usr/local/uvm/lookup github.com > /dev/null'; uc exec -- /usr/local/uvm/resident $C $C.01
for v in b c; do for k in dyld all plain; do boot $k $k-$v; grep -a "net: en0" vm/serial.log | cut -c1-200; done; boot dyld quiet-$v BOOT_ARGS=serial=0; done; boot dyld quiet-a BOOT_ARGS=serial=0
d=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage vm/BaseSystem.cdr | awk 'NR==1 {print $1}'); v=$(python3 "$R/volumes.py" "$d" | awk -F'\t' '$2 ~ /Base System/ {print $1}')
diskutil apfs list | head -40; sudo mkdir -p /tmp/bs; sudo mount -t apfs -o rdonly "/dev/$v" /tmp/bs
echo "== where the space goes (MB)"; sudo du -xm -d 3 /tmp/bs | sort -rn | head -45; sudo umount /tmp/bs; hdiutil detach "$d" > /dev/null
