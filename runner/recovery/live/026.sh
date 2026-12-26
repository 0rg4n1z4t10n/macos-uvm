# 026: the runner's normal way: amfi_get_out_of_my_way=1, the job as launchd's job of the layer. Image keeps the
# "runner" recipe (securityd, trustd, dirhelper); if the runner can't reach GitHub, again with configd, notifyd and code signing too.
cd "$OUT"; R=$GITHUB_WORKSPACE/runner/recovery
ws=$GITHUB_WORKSPACE; GITHUB_WORKSPACE=$(cd "$VMM/.." && pwd); . "$VMM/ci/image.sh"; GITHUB_WORKSPACE=$ws
export UNCOMPRESS="System/Library/dyld usr/lib/dyld" NETKEY=com.apple.security.uvm-names-network-interfaces KCBOOT=1 NET=1
A="serial=0 amfi_get_out_of_my_way=1"
"$R/layer.sh" "$OUT/layer" || exit 1
rm -rf layerdir; mkdir layerdir; ditto layer layerdir
"$R/mkdisk.sh" "$OUT/layerdir" "$OUT/layer.cdr" actions-runner 4g || exit 1
core=$VMM/hv/build/uvm-vmm-core
for v in runner wider; do
  case $v in
    runner) keep='securityd$|trustd|dirhelper' ;;
    wider) keep='securityd$|trustd|dirhelper|configd|notifyd|CodeSigningHelper|MobileFileIntegrity' ;;
  esac
  echo "== image $v: KEEP='$keep'"
  image $v JOB="agent net dns" TRIM=1 BOOT_ARGS="$A" KEEP="$keep" || continue
  ok=0
  for k in 1 2; do
    down; cp -c layer.cdr vm/data.cdr
    boot $v $v-$k BOOT_ARGS="$A"
    uc exec -i --timeout 300 -- /bin/bash -s 1 < "$R/ci/vmtest4.sh"
    sleep 2
    uc exec -i --timeout 300 -- /bin/bash -s 2 < "$R/ci/vmtest4.sh" | tee part2.txt
    grep -qE 'NotFound|Unauthorized|Bad credentials|404' part2.txt && ok=1
    s=$(date +%s)
    uc exec --timeout 20 -- /sbin/shutdown -h now > /dev/null 2>&1
    for _ in $(seq 60); do pgrep -f "$core" > /dev/null || break; sleep 1; done
    pgrep -f "$core" > /dev/null && echo "-- still running after 60 s" || echo "-- VM gone $(( $(date +%s) - s )) s after shutdown"
  done
  [ $ok = 1 ] && { echo "== $v: the runner reached GitHub"; break; }
  echo "== $v: the runner didn't reach GitHub"
done
down
echo "026 done"
