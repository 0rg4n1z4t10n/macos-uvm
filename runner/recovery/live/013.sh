# 013: Recovery in uvm-vmm with the layer disk: DNS, then what a job does
# without GitHub registering it: the runner's programs, Node, git over HTTPS,
# an archive download and checksum, and the runner reaching GitHub's API.
cd "$OUT"
"$VMM/ci/vm-down.sh" > /dev/null 2>&1
[ -f data.cdr ] || { echo "no layer disk"; exit 1; }
mkdir -p vm; cp -c data.cdr vm/data.cdr
NET=1 CPUS=4 MEM=6G "$VMM/ci/vm-up.sh" || { tail -40 vm/serial.log | cut -c1-200; exit 1; }
vmsh=$VMM/ci/vmsh.py
$vmsh -t 200 'for i in $(seq 120); do [ -e /Volumes/uvmdata/runner-env.sh ] && break; sleep 1; done; echo "layer disk after $i s"
for i in $(seq 60); do ifconfig en0 2>/dev/null | grep -q "inet " && break; sleep 1; done; echo "en0 after $i s"
/Volumes/uvmdata/net-dns.sh; scutil --dns | grep nameserver | head -3; tail -4 /etc/hosts'
$vmsh -t 900 - <<'S'
. /Volumes/uvmdata/runner-env.sh; cd /Volumes/uvmdata/actions-runner
t() { local s=$(date +%s); "$@"; local rc=$?; echo "   [rc=$rc, $(( $(date +%s) - s )) s]"; }
echo "-- name lookups"; for h in github.com api.github.com codeload.github.com pipelines.actions.githubusercontent.com results-receiver.actions.githubusercontent.com; do curl -s -m 10 -o /dev/null -w "$h: %{remote_ip}\n" "https://$h/" || echo "$h: failed"; done
echo "-- Runner.Listener"; t ./bin/Runner.Listener --version
n=$(ls externals/node*/bin/node | head -1)
echo "-- node"; t $n -e 'console.log(process.version, process.arch)'
t $n --jitless -e 'console.log("jitless", process.version)'
t $n -e 'fetch("https://api.github.com/zen").then(r => r.text()).then(t => console.log("node fetch:", t))'
echo "-- git clone over HTTPS"; t git clone -q --depth 1 https://github.com/actions/checkout.git /Volumes/uvmdata/tmp/checkout && git -C /Volumes/uvmdata/tmp/checkout log --oneline -1
echo "-- archive, gzip, checksum"; t curl -fsSL -o /Volumes/uvmdata/tmp/a.tgz https://codeload.github.com/actions/setup-node/tar.gz/refs/heads/main && tar -tzf /Volumes/uvmdata/tmp/a.tgz | wc -l && shasum -a 256 /Volumes/uvmdata/tmp/a.tgz | cut -c1-16
echo "-- run a JavaScript action's code with node"; t $n -e 'const c = require("/Volumes/uvmdata/tmp/checkout/package.json"); console.log("actions/checkout", c.version)'
echo "-- runner registration with a made-up token (shows .NET HTTPS, DNS and trust)"
perl -e 'alarm shift; exec @ARGV' 120 ./config.sh --unattended --url https://github.com/0rg4n1z4t10n/macos-uvm --token AAAAAAAAAAAAAAAAAAAAAAAAAAAAA --name probe --ephemeral 2>&1 | grep -v "^$" | tail -8
echo "-- a job-like script: checkout, build-ish steps, cache-like archive"
cat > /Volumes/uvmdata/tmp/job.sh <<'J'
set -eo pipefail
cd "$(mktemp -d /Volumes/uvmdata/tmp/job.XXXX)"
git clone -q --depth 1 https://github.com/actions/hello-world-javascript-action.git src
cd src; git log --oneline -1
N=$(ls /Volumes/uvmdata/actions-runner/externals/node*/bin/node | head -1)
INPUT_WHO_TO_GREET=uvm GITHUB_OUTPUT=$PWD/out.txt $N -e 'console.log("action entry:", require("./package.json").main || "index.js")'
tar -czf ../src.tgz . && shasum -a 256 ../src.tgz | cut -c1-16 && du -sh .
J
t bash /Volumes/uvmdata/tmp/job.sh
echo "-- run.sh without configuration"; perl -e 'alarm shift; exec @ARGV' 30 ./run.sh 2>&1 | tail -4
rm -rf /Volumes/uvmdata/tmp/checkout /Volumes/uvmdata/tmp/a.tgz
S
"$VMM/ci/vm-down.sh"
echo "013 done"
