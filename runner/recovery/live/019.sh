# 019: the runner layer on the fast-boot base (process 1 of ours, launchd on demand), PLAN.md's test.
cd "$OUT"; R=$GITHUB_WORKSPACE/runner/recovery
. "$VMM/ci/image.sh"
export UNCOMPRESS="System/Library/dyld usr/lib/dyld" NETKEY=com.apple.security.uvm-names-network-interfaces KCBOOT=1 NET=1
"$R/layer.sh" "$OUT/layer" || exit 1
rm -rf layerdir; mkdir layerdir; ditto layer layerdir
"$R/mkdisk.sh" "$OUT/layerdir" "$OUT/layer.cdr" actions-runner 4g || exit 1
image runner JOB="agent net dns" TRIM=1 BOOT_ARGS="serial=0" KEEP='trustd|notifyd' || exit 1
down; cp -c layer.cdr vm/data.cdr
boot runner runner-b BOOT_ARGS="serial=0"
uc exec -i --timeout 900 -- /bin/bash -s < "$R/ci/vmtest2.sh"
down
echo "019 done"
