# Does macOS take a virtio disk for an SSD, as it now does our AHCI one? DKIOCISSOLIDSTATE and what the driver reports, both kinds.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS=System/Library/dyld KCBOOT=1
[ -f rec-base.cdr ] || image base BOOT_ARGS=serial=0
for d in ahci-hd virtio-blk; do
  boot base "ssd-$d" BOOT_ARGS="serial=0 uvm.net=0" RECDEV=$d
  uc exec -- /bin/sh -c 'mount | head -2; for n in 0 1 2; do perl -e '"'"'open(D, "/dev/rdisk$ARGV[0]") or die "disk$ARGV[0]: $!\n"; $v = pack("L", 9); ioctl(D, 0x4004644f, $v) or die "ioctl: $!\n"; print "disk$ARGV[0] solid state: ", unpack("L", $v), "\n"'"'"' $n; done; ioreg -r -c IOBlockStorageDevice -d 1 -w 0 | grep -iE "o |medium|characteristics" | cut -c1-300'
done
