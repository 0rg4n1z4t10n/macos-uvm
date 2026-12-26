# System files stored unpacked in the image against Apple's compressed ones, and kernel messages off the serial line; three interleaved boots each. First: layer disks, and why the first lookup takes 7 s.
B="$GITHUB_WORKSPACE/vmm/ci"; T="$B/agenttrial.sh"
uc() { sudo python3 "$B/uvmctl.py" --vsock vm "$@"; }
amfi="amfi_get_out_of_my_way=1"
image() { local k=$1; shift; "$B/vm-down.sh" > /dev/null 2>&1; rm -f vm/uvmrec.cdr; "$T" $k-a REBUILD=1 BOOT_TIMEOUT=100 "$@"; grep -a -E "mkrecovery|unpack|^/dev|No space" vm/vm-up.out; mv vm/uvmrec.cdr rec-$k.cdr; }
echo "ROW tag                fw kernel  load1  ready    cmd"
image dyld BOOT_ARGS="serial=3 $amfi" UNCOMPRESS=System/Library/dyld
uc exec -- /bin/sh -c 'cat /var/run/uvm-disks.txt; mount; ls /dev/disk*'; grep -a "disks:" vm/serial.log
uc exec --timeout 90 -- /bin/sh -c 'for q in "A github.com" "AAAA github.com" "A api.github.com" "AAAA api.github.com" "A apple.com" "AAAA apple.com"; do echo "== $q"; dig @192.168.65.1 +tries=1 +time=12 $q | grep -E "Query time|status:|timed out|IN"; done; /usr/local/uvm/lookup ghcr.io codeload.github.com 2>&1 | grep "^getaddrinfo "'
image all BOOT_ARGS="serial=3 $amfi" UNCOMPRESS="System/Library/dyld usr/lib bin sbin usr/bin usr/sbin usr/libexec"
image plain BOOT_ARGS="serial=3 $amfi"
"$B/vm-down.sh" > /dev/null 2>&1; ln -f rec-dyld.cdr vm/uvmrec.cdr; "$T" quiet-a BOOT_TIMEOUT=100 BOOT_ARGS="serial=0 $amfi"
for v in b c; do for k in dyld quiet all plain; do
  "$B/vm-down.sh" > /dev/null 2>&1; rm -f vm/uvmrec.cdr; i=$k s=3; [ $k = quiet ] && i=dyld s=0; ln -f rec-$i.cdr vm/uvmrec.cdr
  "$T" $k-$v BOOT_TIMEOUT=100 BOOT_ARGS="serial=$s $amfi"
done; done; rm -f vm/uvmrec.cdr
