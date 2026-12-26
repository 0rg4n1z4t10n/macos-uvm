#!/bin/bash
# uvm-run.sh: the entry point of a runner VM, `uvm run IMAGE -- /Volumes/actions-runner/uvm-run.sh`.
# Runs the one job whose config the VM was given; without a config it does nothing. With Apple services
# in the layer's jobs file, the job runs as launchd's job (job.sh): only programs launchd starts find
# its services, and process 1 becomes launchd here if it isn't yet. Its output and exit status come back here.
here=$(cd "$(dirname "$0")" && pwd) d=/private/var/run/uvm-runner
cfg=""
for f in /Volumes/uvm-runner/jitconfig "/Volumes/My Shared Files/uvm-runner/jitconfig" $d/jitconfig "$here/jitconfig"; do
  [ -s "$f" ] && { cfg=$f; break; }
done
[ -n "$cfg" ] || { echo "uvm-run: no runner config; nothing to do"; exit 0; }
echo "uvm-run: runner config found at $cfg"
mkdir -p $d && chmod 700 $d && rm -f $d/exit $d/job.log
cp "$cfg" $d/job.jit && chmod 600 $d/job.jit
rm -f "$cfg" 2> /dev/null
node=$(ls "$here"/actions-runner/externals/node*/bin/node 2> /dev/null | tail -1)
name=$(${node:-node} -e 'const j = JSON.parse(Buffer.from(require("fs").readFileSync(process.argv[1], "utf8"), "base64").toString());
process.stdout.write(JSON.parse(Buffer.from(j[".runner"], "base64").toString().replace(/^\uFEFF/, "")).AgentName || "")' $d/job.jit 2> /dev/null | LC_ALL=C tr -cd 'A-Za-z0-9.-' | cut -c1-63)
[ -n "$name" ] && hostname "$name" && echo "uvm-run: host name $name"
grep -q . "$here/jobs" 2> /dev/null || exec "$here/run-job.sh" $d/job.jit
t0=$(date +%s)
if launchctl print system/com.github.uvm.runner-job > /dev/null 2>&1; then
  launchctl kickstart system/com.github.uvm.runner-job
else
  echo "uvm-run: process 1 becomes launchd"
  kill -USR1 1
fi
until [ -e $d/job.log ]; do
  (( $(date +%s) - t0 > 120 )) && { echo "uvm-run: launchd didn't start the job in 120 s"; exit 1; }
  sleep 0.1
done
echo "uvm-run: job started after $(( $(date +%s) - t0 )) s"
tail -n +1 -f $d/job.log & tailer=$!
until [ -e $d/exit ]; do sleep 0.5; done
sleep 0.5; kill $tailer 2> /dev/null
exit "$(cat $d/exit)"
