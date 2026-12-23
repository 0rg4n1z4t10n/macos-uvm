#!/bin/sh
# First program of the uvm recovery image, started by launchd in place of the
# Recovery app. Finds the data volume; with uvm-session on it, serves commands
# on the serial console (shell.sh); otherwise reports what this environment
# offers, runs uvm-run.sh from each volume, and powers off.
echo "UVM-INIT pid $$ up"
for d in /tmp /private/var/run /var/tmp; do
  if mkdir "$d/uvm-init.lock" 2>/dev/null; then break
  elif [ -d "$d/uvm-init.lock" ]; then echo "UVM-INIT pid $$ is a second copy, exiting"; exit 0; fi
done
step() { echo "UVM-STEP $*"; }
data=""
i=0
while [ $i -lt 40 ]; do
  i=$((i + 1))
  for v in /Volumes/*; do [ -e "$v/uvm-run.sh" ] || [ -e "$v/uvm-session" ] || [ -d "$v/actions-runner" ] && data=$v; done
  [ -n "$data" ] && break
  [ "$i" = 10 ] && for dsk in $(diskutil list | awk '/^\/dev\/disk/ {print $1}'); do diskutil mountDisk "$dsk" >/dev/null 2>&1; done
  sleep 0.5
done
echo "UVM-INIT data volume: ${data:-none} (after $i polls)"
work=""
for d in ${data:+$data/work} /private/var/tmp /tmp; do mkdir -p "$d" 2>/dev/null && touch "$d/.uvm-w" 2>/dev/null && { work=$d; break; }; done
export HOME=${work:-/tmp} TMPDIR=${work:-/tmp}/ UVM_WORK=${work:-/tmp} UVM_DATA=$data
echo "UVM-INIT work dir: ${work:-none}"
if [ -n "$data" ] && [ -e "$data/uvm-session" ]; then
  exec /bin/bash /usr/local/uvm/shell.sh
fi
step system; sw_vers; uname -a; sysctl hw.ncpu hw.memsize kern.boottime
step mounts; mount; df -h
step rw-root
if touch /.uvm-rw 2>/dev/null; then echo "root writable"; else
  mount -uw / && touch /.uvm-rw && echo "root writable after mount -uw" || echo "root stays read-only"; fi
step network; ifconfig -a
step tools
for t in sh bash zsh perl python3 ruby curl tar git xcodebuild xcrun clang make ssh sshd ssh-keygen scp nc base64 stty rsync hdiutil diskutil installer softwareupdate codesign security; do
  p=$(command -v $t 2>/dev/null); echo "$t: ${p:-missing}"; done
step runner
r=${data:+$data/actions-runner}
if [ -n "$r" ] && [ -d "$r" ]; then
  cd "$r"
  ./bin/Runner.Listener --version 2>&1 | tail -5; echo "Runner.Listener rc=$?"
  for n in externals/node*/bin/node; do $n -e 'console.log("node", process.version, process.arch)' 2>&1 | tail -3; done
  RUNNER_ALLOW_RUNASROOT=1 ./run.sh 2>&1 | head -8
  cd /
else echo "no runner"; fi
for v in /Volumes/*; do
  [ -x "$v/uvm-run.sh" ] || continue
  step "run $v/uvm-run.sh"; "$v/uvm-run.sh" 2>&1; echo "uvm-run.sh rc=$?"
done
step done
echo "UVM-INIT done"
sync
halt -q 2>/dev/null || shutdown -h now
