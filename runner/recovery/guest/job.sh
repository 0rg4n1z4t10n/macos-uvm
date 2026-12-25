#!/bin/bash
# job.sh: launchd's job for the runner (jobs/com.github.uvm.runner-job.plist), so that the runner and its
# steps find launchd's services. Runs the job that uvm-run.sh left, and leaves its exit status for it.
here=$(cd "$(dirname "$0")" && pwd) d=/private/var/run/uvm-runner
[ -s $d/job.jit ] || exit 0
"$here/services.sh"
"$here/run-job.sh" $d/job.jit
echo $? > $d/exit.tmp && mv $d/exit.tmp $d/exit
