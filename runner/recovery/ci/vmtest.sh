# vmtest.sh: run inside the VM as root, with the layer at /Volumes/uvmdata.
# What a job does without GitHub registering it: names, the runner's own
# programs, Node, git over HTTPS, an archive and checksum, a job-like script,
# and the runner reaching GitHub's API with a made-up token.
. /Volumes/uvmdata/runner-env.sh; cd /Volumes/uvmdata/actions-runner
t() { local s=$(date +%s); "$@"; local rc=$?; echo "   [rc=$rc, $(( $(date +%s) - s )) s]"; }
echo "-- boot-args: $(sysctl -n kern.bootargs)"
echo "-- name lookups"
for h in github.com api.github.com codeload.github.com pipelines.actions.githubusercontent.com results-receiver.actions.githubusercontent.com; do
  curl -s -m 10 -o /dev/null -w "$h: %{remote_ip}\n" "https://$h/" || echo "$h: failed"
done
echo "-- Runner.Listener"; t ./bin/Runner.Listener --version
n=$(ls externals/node*/bin/node | head -1)
echo "-- node"; t $n -e 'console.log(process.version, process.arch)'
t $n -e 'fetch("https://api.github.com/zen").then(r => r.text()).then(t => console.log("node fetch:", t))'
echo "-- git clone over HTTPS"
t git clone -q --depth 1 https://github.com/actions/checkout.git /Volumes/uvmdata/tmp/checkout && git -C /Volumes/uvmdata/tmp/checkout log --oneline -1
echo "-- archive, gzip, checksum"
t curl -fsSL -o /Volumes/uvmdata/tmp/a.tgz https://codeload.github.com/actions/setup-node/tar.gz/refs/heads/main && tar -tzf /Volumes/uvmdata/tmp/a.tgz | wc -l && shasum -a 256 /Volumes/uvmdata/tmp/a.tgz | cut -c1-16
echo "-- a job-like script"
cat > /Volumes/uvmdata/tmp/job.sh <<'J'
set -eo pipefail
cd "$(mktemp -d /Volumes/uvmdata/tmp/job.XXXX)"
git clone -q --depth 1 https://github.com/actions/hello-world-javascript-action.git src
cd src; git log --oneline -1
N=$(ls /Volumes/uvmdata/actions-runner/externals/node*/bin/node | head -1)
$N -e 'console.log("action entry:", require("./action.yml") || "")' 2>/dev/null || $N -e 'console.log("package:", require("./package.json").name)'
tar -czf ../src.tgz . && shasum -a 256 ../src.tgz | cut -c1-16 && du -sh .
sudo -E echo "sudo stand-in ok"
J
t bash /Volumes/uvmdata/tmp/job.sh
echo "-- runner registration with a made-up token (shows .NET HTTPS, DNS and trust)"
perl -e 'alarm shift; exec @ARGV' 120 ./config.sh --unattended --url https://github.com/0rg4n1z4t10n/macos-uvm --token AAAAAAAAAAAAAAAAAAAAAAAAAAAAA --name probe --ephemeral 2>&1 | grep -v "^$" | tail -8
rm -rf /Volumes/uvmdata/tmp/checkout /Volumes/uvmdata/tmp/a.tgz /Volumes/uvmdata/tmp/job.*
echo "vmtest done"
