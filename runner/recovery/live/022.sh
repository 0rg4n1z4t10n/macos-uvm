# 022: the runner's normal way: amfi_get_out_of_my_way=1, image keeps trustd and dirhelper, the job as launchd's job of the layer.
cd "$OUT"; R=$GITHUB_WORKSPACE/runner/recovery
ws=$GITHUB_WORKSPACE; GITHUB_WORKSPACE=$(cd "$VMM/.." && pwd); . "$VMM/ci/image.sh"; GITHUB_WORKSPACE=$ws
export UNCOMPRESS="System/Library/dyld usr/lib/dyld" NETKEY=com.apple.security.uvm-names-network-interfaces KCBOOT=1 NET=1
"$R/layer.sh" "$OUT/layer" || exit 1
rm -rf layerdir; mkdir layerdir; ditto layer layerdir
"$R/mkdisk.sh" "$OUT/layerdir" "$OUT/layer.cdr" actions-runner 4g || exit 1
image runner2 JOB="agent net dns" TRIM=1 BOOT_ARGS="serial=0 amfi_get_out_of_my_way=1" KEEP='trustd|dirhelper' || exit 1
for k in 1 2; do
  down; cp -c layer.cdr vm/data.cdr
  boot runner2 runner2-$k BOOT_ARGS="serial=0 amfi_get_out_of_my_way=1"
  uc exec -i --timeout 300 -- /bin/bash -s 1 < "$R/ci/vmtest4.sh"
  sleep 2
  uc exec -i --timeout 300 -- /bin/bash -s 2 < "$R/ci/vmtest4.sh"
  core=$VMM/hv/build/uvm-vmm-core; s=$(date +%s)
  uc exec --timeout 20 -- /sbin/shutdown -h now > /dev/null 2>&1
  for _ in $(seq 60); do pgrep -f "$core" > /dev/null || break; sleep 1; done
  pgrep -f "$core" > /dev/null && echo "-- still running after 60 s" || echo "-- VM gone $(( $(date +%s) - s )) s after shutdown"
done
down
echo "022 done"
