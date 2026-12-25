# vmtest3.sh: run in the VM as root over the agent, layer at /Volumes/actions-runner, base image with
# KEEP='MobileFileIntegrity|trustd|dirhelper'. The runner's start and a job's steps without a registration.
# LAUNCHD=0 (boot argument amfi_get_out_of_my_way=1): all of it without Apple's services first, then
# the runner's own connection again with trustd and dirhelper only.
L=/Volumes/actions-runner
for i in $(seq 30); do [ -e $L/runner-env.sh ] && break; sleep 1; done
echo "-- layer after $i s"
. $L/runner-env.sh
ms() { perl -MTime::HiRes=time -e 'printf "%d", time * 1000' 2> /dev/null || echo $(( $(date +%s) * 1000 )); }
t() { local s; s=$(ms); "$@" < /dev/null; local rc=$?; echo "   [rc=$rc, $(( $(ms) - s )) ms]"; }
cap() { perl -e 'alarm shift; exec @ARGV' "$@"; }
echo "-- boot arguments: $(sysctl -n kern.bootargs)"
if [ "${LAUNCHD:-1}" = 1 ]; then
  echo "-- 1. Apple's services: launchd with amfid, trustd, dirhelper"; t $L/services.sh
  launchctl list 2>/dev/null | awk 'NR > 1 {print $3}' | grep -v "^com.github" | tr '\n' ' '; echo
else
  echo "-- 1. no launchd: process 1 is $(ps -o comm= -p 1)"
fi
for d in actions-runner actions-runner.adhoc; do
  echo "-- 2. $d as it is: Runner.Listener and its Node"
  cd $L/$d || continue
  n=$(ls externals/node*/bin/node | sort -V | tail -1)
  t cap 300 ./bin/Runner.Listener --version
  t cap 300 $n --version; t cap 60 $n --version
  if cap 60 ./bin/Runner.Listener --version < /dev/null > /dev/null 2>&1 && cap 60 $n --version < /dev/null > /dev/null 2>&1; then
    echo "   $d works"; R=$L/$d; break
  fi
  codesign -dv ./bin/Runner.Listener 2>&1 | grep -E "Authority|TeamIdentifier|flags" | head -3
done
[ -n "${R:-}" ] || { echo "no runner copy works"; exit 1; }
cd "$R"; n=$(ls externals/node*/bin/node | sort -V | tail -1)
echo "-- 3. a job's steps, without a registration"
w=$L/tmp/work; rm -rf $w; mkdir -p $w; cd $w
echo "   checkout as actions/checkout does it without git: the repository's tarball over the REST API"
t cap 120 $R/$n -e '
const fs = require("fs");
fetch("https://api.github.com/repos/actions/hello-world-javascript-action/tarball", {headers: {"User-Agent": "uvm"}})
  .then(r => r.arrayBuffer()).then(b => { fs.writeFileSync("src.tgz", Buffer.from(b)); console.log("   tarball", b.byteLength, "bytes"); })'
t tar -xzf src.tgz
echo "   checkout with git"
t cap 120 git clone -q --depth 1 https://github.com/actions/hello-world-javascript-action.git repo && git -C repo log --oneline -1
echo "   a Node action as the runner starts one"
export GITHUB_OUTPUT=$w/out GITHUB_STEP_SUMMARY=$w/summary GITHUB_ENV=$w/env GITHUB_PATH=$w/path RUNNER_TEMP=$w
: > "$GITHUB_OUTPUT"
for m in repo/dist/index.js repo/index.js; do [ -f "$m" ] && { t cap 120 env "INPUT_WHO-TO-GREET=uvm" $R/$n "$m" 2>&1 | tail -3; break; }; done
echo "   outputs: $(tr '\n' ' ' < "$GITHUB_OUTPUT" | cut -c1-200)"
echo "   bash steps"
t bash -eo pipefail -c 'echo "uname: $(uname -rm)"; echo "sw_vers: $(sw_vers -productVersion 2>/dev/null)"; df -h / | tail -1; sha256sum src.tgz | cut -c1-16; gzip -t src.tgz && echo gzip ok'
echo "-- 4. the runner's own start with a made-up token"
reg() { cd "$R" && cap 120 ./config.sh --unattended --url https://github.com/0rg4n1z4t10n/macos-uvm --token AAAAAAAAAAAAAAAAAAAAAAAAAAAAA --name probe --ephemeral 2>&1 | grep -v "^$" | tail -4; }
t reg
echo "-- 5. uvm-run.sh with a config that isn't a real one"
[ "${LAUNCHD:-1}" = 1 ] || : > $L/jobs
mkdir -p /private/var/run/uvm-runner; printf 'bm90IGEgcmVhbCBjb25maWc=' > /private/var/run/uvm-runner/jitconfig
export RUNNER_DIR=${R##*/}
t cap 120 $L/uvm-run.sh 2>&1 | tail -6
[ -e /private/var/run/uvm-runner/jitconfig ] && echo "   config left behind" || echo "   config gone"
if [ "${LAUNCHD:-1}" != 1 ]; then
  echo "-- 7. trustd and dirhelper only, for the runner's TLS"; printf '%s\n' trustd bsd.dirhelper > $L/jobs
  t $L/services.sh
  launchctl list 2>/dev/null | awk 'NR > 1 {print $3}' | grep -v "^com.github" | tr '\n' ' '; echo
  t reg; t reg
  t cap 60 $R/$n --version
fi
rm -rf $w; echo "vmtest3 done"
