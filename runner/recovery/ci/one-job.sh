#!/bin/bash
# one-job.sh: the host side of .github/workflows/runner-job.yml. uvm-runner with one pool of one VM of the image named in
# runner/recovery/ci/job-request, labelled uvm-ci-RUN; waits until this run's "job" job ends, stops uvm-runner, and checks
# that no runner with this run's label is left. Env: UVM_RUNNER_TOKEN, GITHUB_TOKEN (pull, and actions: read).
set -uo pipefail
root=$(cd "$(dirname "$0")/../../.." && pwd)
image=$(sed -n 's/^image=//p' "$root/runner/recovery/ci/job-request")
[ -n "$image" ] || { echo "job-request names no image"; exit 1; }
label=uvm-ci-$GITHUB_RUN_ID
out=$root/one-job; mkdir -p "$out"
export UVM_RUNNER_HOME; UVM_RUNNER_HOME=$(mktemp -d); chmod 700 "$UVM_RUNNER_HOME"
hdr=$UVM_RUNNER_HOME/h
( umask 077; printf 'Authorization: Bearer %s\n' "$UVM_RUNNER_TOKEN" > "$hdr" )
cfg=$UVM_RUNNER_HOME/config.json
cat > "$cfg" <<JSON
{
  "github": {"repo": "$GITHUB_REPOSITORY", "auth": "token"},
  "credentialStore": "file",
  "maxVMs": 1,
  "pools": [{
    "name": "ci", "image": "$image", "size": 1,
    "labels": ["self-hosted", "macOS", "X64", "$label"],
    "cpus": 4, "memory": "4GiB", "workFolder": "_work",
    "command": ["/Volumes/actions-runner/uvm-run.sh"],
    "maxLifetime": "40m", "bootTimeout": "10m"
  }]
}
JSON
printf '%s\n' "$UVM_RUNNER_TOKEN" | uvm-runner credentials set-token --config "$cfg" > /dev/null || { echo "uvm-runner could not store the token"; exit 1; }; unset UVM_RUNNER_TOKEN
fail=0
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fail=1; fi; }
api="https://api.github.com/repos/$GITHUB_REPOSITORY"
left() {
  curl -sS -H @"$hdr" -H "Accept: application/vnd.github+json" "$api/actions/runners?per_page=100" |
    python3 -c 'import json,sys; print(sum(any(l["name"] == sys.argv[1] for l in r["labels"]) for r in json.load(sys.stdin)["runners"]))' "$label"
}
jobstate() {
  curl -sS -H "Authorization: Bearer $GITHUB_TOKEN" "$api/actions/runs/$GITHUB_RUN_ID/jobs" |
    python3 -c 'import json,sys; j=[j for j in json.load(sys.stdin)["jobs"] if j["name"] == "A job in a uvm VM"]; print(j[0]["status"], j[0]["conclusion"] if j else "") if j else print("none")'
}

s=$(date +%s)
uvm pull "$image" > "$out/pull.txt" 2>&1; st=$?; tail -3 "$out/pull.txt"
check "the runner image pulls from GHCR, base and services made here ($(( $(date +%s) - s )) s)" '[ $st = 0 ]'
uvm-runner doctor --config "$cfg" 2>&1 | grep -v -i token | tail -15
uvm-runner run --config "$cfg" > "$out/log.txt" 2>&1 & pid=$!
s=$(date +%s) state=""
while :; do
  state=$(jobstate)
  case $state in completed*) break ;; esac
  kill -0 "$pid" 2> /dev/null || { echo "uvm-runner stopped by itself"; break; }
  (( $(date +%s) - s > 2700 )) && { echo "the job didn't end in 45 minutes ($state)"; break; }
  sleep 15
done
echo "job: $state after $(( $(date +%s) - s )) s"
kill -TERM "$pid" 2> /dev/null; wait "$pid"
grep -E "level=(INFO|WARN|ERROR)" "$out/log.txt" | grep -vi "jitconfig\|token\|authorization\|bearer" | cut -c1-240 > "$out/summary.txt"
tail -30 "$out/summary.txt"
check "the job ran in a uvm VM and passed" '[ "$state" = "completed success" ]'
check "uvm-runner saw it run a job" 'grep -q "ran_job=true" "$out/log.txt"'
uvm-runner cleanup --config "$cfg" > "$out/cleanup.txt" 2>&1 || tail -5 "$out/cleanup.txt"
n=$(left)
check "no runner of this run is left on GitHub ($n)" '[ "$n" = 0 ]'
check "no VM is left" '[ -z "$(uvm ps -q 2> /dev/null)" ]'
rm -rf "$UVM_RUNNER_HOME" "$out/log.txt"
exit $fail
