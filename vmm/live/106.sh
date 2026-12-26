# The dyld shared cache stored unpacked in the image against Apple's compressed one, three boots each, interleaved; layer disks mounted by process 1.
make -C "$GITHUB_WORKSPACE/vmm/guest" 2>&1 | grep -i -E "error|warning"
B="$GITHUB_WORKSPACE/vmm/ci"; T="$B/agenttrial.sh"
uc() { sudo python3 "$B/uvmctl.py" --vsock vm "$@"; }
args="serial=3 amfi_get_out_of_my_way=1"
echo "ROW tag                fw kernel  load1  ready    cmd"
"$T" dyld-a REBUILD=1 BOOT_TIMEOUT=100 BOOT_ARGS="$args" UNCOMPRESS=System/Library/dyld
grep -a -E "mkrecovery|resize|Error|^/dev" vm/vm-up.out; mv vm/uvmrec.cdr rec-dyld.cdr
uc exec -- /bin/sh -c 'cat /var/run/uvm-disks.txt; mount; ls /dev/disk*'; grep -a "disks:" vm/serial.log
"$T" plain-a REBUILD=1 BOOT_TIMEOUT=100 BOOT_ARGS="$args"; mv vm/uvmrec.cdr rec-plain.cdr
for v in b c; do for k in dyld plain; do
  "$B/vm-down.sh" > /dev/null 2>&1; ln -f rec-$k.cdr vm/uvmrec.cdr; "$T" $k-$v BOOT_TIMEOUT=100 BOOT_ARGS="$args"; rm -f vm/uvmrec.cdr
done; done
