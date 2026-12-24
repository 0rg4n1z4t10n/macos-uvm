# 120 again: the often read parts of the library cache unpacked, and our own entitlement for the network card; first with messages on, because the network never came up there.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
make -C "$GITHUB_WORKSPACE/vmm/guest" 2>&1 | grep -i -E "error|warning"
image hot HOTRAW=1; grep -a -E "chunks|mkrecovery|^/dev|rror" vm/vm-up.out; grep -a -E "net:|uvm-net|AMFI|configd|killed" vm/serial.log | tail -25 | cut -c1-200
uc exec -- /bin/sh -c '/usr/local/uvm/uvm-net net en0 & sleep 3; echo "exit $?"; ifconfig -l; ls -la /usr/local/uvm'
boot hot netent-log OC_FLAGS=--own-net-entitlement; grep -a -E "net:|uvm-net|AMFI" vm/serial.log | tail -12 | cut -c1-200
uc exec -- /usr/local/uvm/resident /System/Library/dyld/dyld_shared_cache_x86_64 /System/Library/dyld/dyld_shared_cache_x86_64.01
[ -f rec-plain.cdr ] || image plain BOOT_ARGS=serial=0
[ -f rec-dyld.cdr ] || image dyld UNCOMPRESS=System/Library/dyld BOOT_ARGS=serial=0
t() { case $1 in ent) boot hot ent-$2 BOOT_ARGS=serial=0 OC_FLAGS=--own-net-entitlement ;; *) boot $1 $1-$2 BOOT_ARGS=serial=0 ;; esac; }
for k in hot plain dyld ent; do t $k 4; done; for k in ent dyld plain hot; do t $k 5; done; for k in plain hot ent dyld; do t $k 6; done
