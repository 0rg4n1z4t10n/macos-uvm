# The image without asr's snapshot, dyld stored unpacked too: packed size, boots beside the one before.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export NETKEY=$KEY KCBOOT=1
image old UNCOMPRESS=System/Library/dyld BOOT_ARGS=serial=0
down; rm -f vm/BaseSystem-3072m.cdr
image new UNCOMPRESS="System/Library/dyld usr/lib/dyld" BOOT_ARGS=serial=0; grep -a -i "snapshot" vm/vm-up.out
for i in 1 2; do boot new new-$i BOOT_ARGS=serial=0; boot old old-$i BOOT_ARGS=serial=0; done
down; cp -c rec-new.cdr z.cdr; time "$GITHUB_WORKSPACE/vmm/recovery/clearfree.sh" z.cdr
for z in "zstd -3 -T0" "zstd -9 -T0"; do t=$SECONDS; echo "cleared, $z: $($z -c z.cdr | wc -c) bytes in $((SECONDS - t)) s"; done
