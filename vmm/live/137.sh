# Packed size again with the free space cleared: it still held the packed library cache that unpacking replaced.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS=System/Library/dyld NETKEY=$KEY KCBOOT=1; [ -f rec-base.cdr ] || image base BOOT_ARGS=serial=0
down; cp -c rec-base.cdr z.cdr; d=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage z.cdr | awk 'NR==1 {print $1}')
v=$(python3 "$GITHUB_WORKSPACE/vmm/recovery/volumes.py" "$d" | awk -F'\t' '$2 ~ /Base System/ {print $1}'); m=$(mktemp -d); sudo mount -t apfs "/dev/$v" "$m"; df -m "$m" | tail -1
sudo python3 "$GITHUB_WORKSPACE/vmm/recovery/extents.py" "$m"/System/Library/dyld/dyld_shared_cache_x86_64{,.01} "$m"/usr/lib/dyld "$m"/usr/local/uvm/uvm-init
time sudo sh -c 'dd if=/dev/zero of="$1/zeros" bs=1m 2> /dev/null; sync; rm "$1/zeros"; sync' - "$m"
sudo umount "$m"; hdiutil detach "$d" > /dev/null
for z in "zstd -3 -T0"; do echo "cleared, $z: $($z -c z.cdr | wc -c) bytes of $(du -k z.cdr | cut -f1) KB on disk"; done
