# vmtest4.sh PART: in the VM over the agent, layer at /Volumes/actions-runner, booted with
# amfi_get_out_of_my_way=1, image keeps securityd, trustd and dirhelper. Part 1 before launchd, part 2 over a new connection after it.
L=/Volumes/actions-runner
for i in $(seq 30); do [ -e $L/runner-env.sh ] && break; sleep 1; done
. $L/runner-env.sh
ms() { perl -MTime::HiRes=time -e 'printf "%d", time * 1000' 2> /dev/null || echo $(( $(date +%s) * 1000 )); }
t() { local s; s=$(ms); "$@" < /dev/null; local rc=$?; echo "   [rc=$rc, $(( $(ms) - s )) ms]"; }
cap() { perl -e 'alarm shift; exec @ARGV' "$@"; }
R=$L/actions-runner
reg() { cd "$R" && cap 120 ./config.sh --unattended --url https://github.com/0rg4n1z4t10n/macos-uvm --token AAAAAAAAAAAAAAAAAAAAAAAAAAAAA --name probe --ephemeral 2>&1 | grep -v "^$" | tail -3; }
echo "-- part ${1:-1}: process 1 is $(ps -o comm= -p 1); layer after $i s; $(sysctl -n kern.bootargs)"
if [ "${1:-1}" = 1 ]; then
  echo "-- the layer's notes: $(cat /var/run/uvm-layers/* 2> /dev/null | tr '\n' ' ' | cut -c1-300)"
  echo "-- PATH of this command: $PATH" | cut -c1-200
  echo "-- uvm-run.sh with a config that isn't a real one: the job runs as launchd's job"
  mkdir -p /private/var/run/uvm-runner; printf 'bm90IGEgcmVhbCBjb25maWc=' > /private/var/run/uvm-runner/jitconfig
  t cap 180 $L/uvm-run.sh 2>&1 | tail -8
  [ -e /private/var/run/uvm-runner/jitconfig ] || [ -e /private/var/run/uvm-runner/job.jit ] && echo "   config left behind" || echo "   config gone"
else
  echo "-- launchd's jobs: $(launchctl list 2>/dev/null | awk 'NR > 1 {print $3}' | tr '\n' ' ')"
  echo "-- the runner's connection to GitHub with a made-up token"; t reg; t reg
  echo "-- TLS through Security.framework from a shell"; t cap 60 /usr/bin/curl -sS -o /dev/null -w '%{http_code}\n' https://api.github.com/zen
  echo "-- a second job in the same VM: uvm-run.sh again, launchd already running"
  printf 'bm90IGEgcmVhbCBjb25maWc=' > /private/var/run/uvm-runner/jitconfig
  t cap 120 $L/uvm-run.sh 2>&1 | tail -5
fi
