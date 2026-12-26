# The middle way: only the often read parts of the library cache unpacked, everything else as Apple compressed it, in an image of the same size; against packed and unpacked. Three boots each, rotated.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
make -C "$GITHUB_WORKSPACE/vmm/guest" 2>&1 | grep -i -E "error|warning"
[ -f rec-plain.cdr ] || image plain BOOT_ARGS=serial=0
[ -f rec-dyld.cdr ] || image dyld UNCOMPRESS=System/Library/dyld BOOT_ARGS=serial=0
image hot HOTRAW=1 BOOT_ARGS=serial=0; grep -a -E "chunks|mkrecovery|^/dev|rror" vm/vm-up.out
uc exec -- /usr/local/uvm/resident /System/Library/dyld/dyld_shared_cache_x86_64 /System/Library/dyld/dyld_shared_cache_x86_64.01
t() { boot $1 $1-$2 BOOT_ARGS=serial=0; }
for k in plain dyld; do t $k 1; done; for k in hot plain dyld; do t $k 2; done; for k in dyld hot plain; do t $k 3; done; t hot 4
echo "== our own entitlement for naming the network card"
for i in 1 2 3; do boot hot netent-$i BOOT_ARGS=serial=0 OC_FLAGS=--own-net-entitlement; done
uc exec -- /bin/sh -c 'ifconfig en0 | grep inet; ps ax -o comm | grep -c configd'; boot hot netent-log BOOT_ARGS=serial=3 OC_FLAGS=--own-net-entitlement; grep -a -E "net:|uvm-net" vm/serial.log | cut -c1-200
