#!/bin/bash
# End-to-end smoke test of uvm-runner on Linux or macOS, with a fake GitHub API
# and a fake uvm that pretends to boot a guest, run one job and power off.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
port="${PORT:-18080}"
trap 'kill $(jobs -p) 2>/dev/null || true; rm -rf "$work"' EXIT

(cd "$here/.." && go build -o "$work/uvm-runner" ./cmd/uvm-runner)
python3 "$here/fake_github.py" "$port" &
sleep 1

cat >"$work/uvm" <<FAKE
#!/bin/bash
api=http://127.0.0.1:$port/orgs/acme/actions/runners
case "\$1" in
  pull|rm) exit 0 ;;
  ls) echo '[]'; exit 0 ;;
  run)
    while [ \$# -gt 1 ]; do case "\$1" in -v) share="\${2%%:*}"; shift ;; --name) name="\$2"; shift ;; esac; shift; done
    trap 'exit 143' TERM
    [ -s "\$share/jitconfig" ] || { echo "no jitconfig" >&2; exit 1; }
    id=\$(curl -s --noproxy '*' "\$api" | python3 -c "import json,sys;print([r['id'] for r in json.load(sys.stdin)['runners'] if r['name']=='\$name'][0])")
    p() { curl -s --noproxy '*' -X PATCH -d "\$1" "\$api/\$id" >/dev/null; }
    sleep 0.3; p '{"status":"online"}'; sleep 0.4; p '{"busy":true}'; sleep 0.4; p '{"gone":true}'; sleep 0.2
    exit 0 ;;
esac
FAKE
chmod +x "$work/uvm"

export UVM_RUNNER_HOME="$work/home" UVM_RUNNER_LOGS="$work/logs" UVM_RUNNER_POLL_INTERVAL=100ms
r="$work/uvm-runner"
$r init --org acme --image ghcr.io/acme/macos-runner:latest --host-id ci1 --credential-store file >/dev/null
python3 - "$work/home/config.json" "$work/uvm" "$port" <<'PY'
import json, sys
p, uvm, port = sys.argv[1:]
c = json.load(open(p)); c["github"]["apiURL"] = f"http://127.0.0.1:{port}"; c["uvmPath"] = uvm
json.dump(c, open(p, "w"))
PY
echo test-token | $r credentials set-token >/dev/null
$r doctor

$r run >"$work/service.log" 2>&1 &
svc=$!
sleep 6
$r status
kill -TERM "$svc"
wait "$svc"

jobs_run=$($r status --json | python3 -c "import json,sys;print(sum(s['jobsRun'] for s in json.load(sys.stdin)['slots']))")
left=$(curl -s --noproxy '*' "http://127.0.0.1:$port/orgs/acme/actions/runners" | python3 -c "import json,sys;print(json.load(sys.stdin)['total_count'])")
slots=$(ls -A "$work/home/state/slots" | wc -l)
echo "jobs run: $jobs_run, registrations left: $left, slot dirs left: $slots"
if [ "$jobs_run" -lt 4 ] || [ "$left" -ne 0 ] || [ "$slots" -ne 0 ]; then
	cat "$work/service.log"
	exit 1
fi
echo "e2e: ok"
