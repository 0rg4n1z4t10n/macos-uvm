# 024: a real job, on an image without the unpacked library cache (no repack.sh: its Preboot copy failed in run 51827648494). A one-time registration with this session's label first (a refusal ends it in seconds), a VM of 026's image with it, uvm-probe.yml for it to take.
cd "$OUT"; R=$GITHUB_WORKSPACE/runner/recovery
[ -s "$UVM_GH_HEADER" ] || { echo "no repository secret UVM_RUNNER_TOKEN: nothing to do"; exit 0; }
ws=$GITHUB_WORKSPACE; GITHUB_WORKSPACE=$(cd "$VMM/.." && pwd); . "$VMM/ci/image.sh"; GITHUB_WORKSPACE=$ws
export NETKEY=com.apple.security.uvm-names-network-interfaces KCBOOT=1 NET=1
api="https://api.github.com/repos/$GITHUB_REPOSITORY/actions"
gh() { curl -fsS -H @"$1" -H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28" "${@:2}"; }
label=uvm-$GITHUB_RUN_ID-$RANDOM
mask=$(umask); umask 077; mkdir -p jit
gh "$UVM_GH_HEADER" -X POST "$api/runners/generate-jitconfig" -d "{\"name\":\"$label\",\"runner_group_id\":1,\"labels\":[\"self-hosted\",\"macOS\",\"X64\",\"$label\"],\"work_folder\":\"_work\"}" > jit/reply.json ||
  { echo "the one-time registration was refused (runner-token-check.yml says why)"; rm -f jit/reply.json; exit 1; }
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); open(sys.argv[2],"w").write(d["encoded_jit_config"]); open(sys.argv[3],"w").write(str(d["runner"]["id"])); print("registered runner", d["runner"]["id"])' jit/reply.json jit/jitconfig jit/id
rm -f jit/reply.json
id=$(cat jit/id); gone() { gh "$UVM_GH_HEADER" -X DELETE "$api/runners/$id" > /dev/null 2>&1 && echo "-- runner $id removed"; }
trap 'rm -f jit/jitconfig; gone' EXIT
umask "$mask"
[ -f layer.cdr ] || { "$R/layer.sh" "$OUT/layer" && rm -rf layerdir && mkdir layerdir && ditto layer layerdir && "$R/mkdisk.sh" "$OUT/layerdir" "$OUT/layer.cdr" actions-runner 4g; } ||
  { echo "024: the layer build failed, see above; stopping"; exit 1; }
[ -f rec-runner.cdr ] || image runner JOB="agent net dns" TRIM=1 BOOT_ARGS="serial=0 amfi_get_out_of_my_way=1" KEEP='securityd$|trustd|dirhelper' ||
  { echo "024: the image build failed, see above; stopping"; exit 1; }
[ -s rec-runner.cdr ] || { echo "024: no image after the build; stopping"; exit 1; }
down; cp -c layer.cdr vm/data.cdr
boot runner runner-job BOOT_ARGS="serial=0 amfi_get_out_of_my_way=1"
uc exec -- /bin/mkdir -p -m 700 /private/var/run/uvm-runner && uc put -m 600 jit/jitconfig /private/var/run/uvm-runner/jitconfig; rm -f jit/jitconfig
gh "$UVM_ACTIONS_HEADER" -X POST "$api/workflows/uvm-probe.yml/dispatches" -d "{\"ref\":\"$GITHUB_REF_NAME\",\"inputs\":{\"label\":\"$label\"}}" && echo "uvm-probe.yml started for $label"
echo "-- $(date -u +%T) job asked for; VM command starts"
s=$(date +%s)
uc exec --timeout 1200 -- /bin/bash /Volumes/actions-runner/uvm-run.sh 2>&1 | grep -v -i 'jitconfig\|token' | while IFS= read -r l; do echo "$(date -u +%T) $l"; done | tail -60
echo "-- the job's VM command ended after $(( $(date +%s) - s )) s"
gh "$UVM_ACTIONS_HEADER" "$api/workflows/uvm-probe.yml/runs?per_page=5" | python3 -c '
import json,sys
for r in json.load(sys.stdin)["workflow_runs"][:3]: print("probe run", r["id"], r["status"], r["conclusion"], r["created_at"])'
echo "-- runners still registered with $label: $(gh "$UVM_GH_HEADER" "$api/runners?per_page=100" | python3 -c 'import json,sys; print(sum(1 for r in json.load(sys.stdin)["runners"] if r["name"] == sys.argv[1]))' "$label")"
core=$VMM/hv/build/uvm-vmm-core
uc exec --timeout 20 -- /sbin/shutdown -h now > /dev/null 2>&1
for _ in $(seq 60); do pgrep -f "$core" > /dev/null || break; sleep 1; done
down
echo "024 done"
