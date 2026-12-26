# 020: the same layer and image as 019, booted with amfi_get_out_of_my_way=1 and no launchd; then trustd and dirhelper only.
cd "$OUT"; R=$GITHUB_WORKSPACE/runner/recovery
ws=$GITHUB_WORKSPACE; GITHUB_WORKSPACE=$(cd "$VMM/.." && pwd); . "$VMM/ci/image.sh"; GITHUB_WORKSPACE=$ws
export UNCOMPRESS="System/Library/dyld usr/lib/dyld" NETKEY=com.apple.security.uvm-names-network-interfaces KCBOOT=1 NET=1
if [ ! -f layer.cdr ]; then
  "$R/layer.sh" "$OUT/layer" || exit 1
  rm -rf layerdir; mkdir layerdir; ditto layer layerdir
  "$R/mkdisk.sh" "$OUT/layerdir" "$OUT/layer.cdr" actions-runner 4g || exit 1
fi
[ -f rec-runner.cdr ] || image runner JOB="agent net dns" TRIM=1 BOOT_ARGS="serial=0" KEEP='MobileFileIntegrity|trustd|dirhelper' || exit 1
down; cp -c layer.cdr vm/data.cdr
boot runner runner-noamfi BOOT_ARGS="serial=0 amfi_get_out_of_my_way=1"
uc exec -i --timeout 900 -- /usr/bin/env LAUNCHD=0 /bin/bash -s < "$R/ci/vmtest3.sh"
echo "-- 6. the VM ends with the job: shutdown from inside"
core=$VMM/hv/build/uvm-vmm-core; s=$(date +%s)
uc exec --timeout 20 -- /sbin/shutdown -h now > /dev/null 2>&1
for _ in $(seq 60); do pgrep -f "$core" > /dev/null || break; sleep 1; done
pgrep -f "$core" > /dev/null && echo "   still running after 60 s" || echo "   VM gone $(( $(date +%s) - s )) s after shutdown"
down
echo "020 done"
