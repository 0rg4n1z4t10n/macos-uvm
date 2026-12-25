# 019: the runner layer on the fast-boot base, launchd with amfid, trustd and dirhelper: the runner's start and a job's steps.
cd "$OUT"; R=$GITHUB_WORKSPACE/runner/recovery
ws=$GITHUB_WORKSPACE; GITHUB_WORKSPACE=$(cd "$VMM/.." && pwd); . "$VMM/ci/image.sh"; GITHUB_WORKSPACE=$ws
export UNCOMPRESS="System/Library/dyld usr/lib/dyld" NETKEY=com.apple.security.uvm-names-network-interfaces KCBOOT=1 NET=1
"$R/layer.sh" "$OUT/layer" || exit 1
rm -rf layerdir; mkdir layerdir; ditto layer layerdir
"$R/mkdisk.sh" "$OUT/layerdir" "$OUT/layer.cdr" actions-runner 4g || exit 1
image runner JOB="agent net dns" TRIM=1 BOOT_ARGS="serial=0" KEEP='MobileFileIntegrity|trustd|dirhelper' || exit 1
down; cp -c layer.cdr vm/data.cdr
boot runner runner-b BOOT_ARGS="serial=0"
uc exec -i --timeout 900 -- /bin/bash -s < "$R/ci/vmtest3.sh"
echo "-- 6. the VM ends with the job: shutdown from inside"
core=$VMM/hv/build/uvm-vmm-core; s=$(date +%s)
uc exec --timeout 20 -- /sbin/shutdown -h now > /dev/null 2>&1
for _ in $(seq 60); do pgrep -f "$core" > /dev/null || break; sleep 1; done
pgrep -f "$core" > /dev/null && echo "   still running after 60 s" || echo "   VM gone $(( $(date +%s) - s )) s after shutdown"
down
echo "019 done"
