#!/bin/sh
# First program of the uvm recovery image, started by launchd in place of the
# Recovery app. Reports what this environment offers, then powers off.
echo "UVM-INIT pid $$ up"
lock=""
for d in /tmp /private/var/run /var/tmp; do
  if mkdir "$d/uvm-init.lock" 2>/dev/null; then lock=$d; break
  elif [ -d "$d/uvm-init.lock" ]; then echo "UVM-INIT pid $$ is a second copy, exiting"; exit 0; fi
done
echo "UVM-INIT writable lock dir: ${lock:-none}"
step() { echo "UVM-STEP $*"; }
step system; sw_vers; uname -a; sysctl hw.ncpu hw.memsize kern.boottime
step mounts; mount; df -h
step rw-root
if touch /.uvm-rw 2>/dev/null; then echo "root writable"; else
  mount -uw / && touch /.uvm-rw && echo "root writable after mount -uw" || echo "root stays read-only"; fi
work=""
step data-disk
data=""
i=0
while [ $i -lt 40 ]; do
  i=$((i + 1))
  for v in /Volumes/*; do [ -e "$v/uvm-run.sh" ] || [ -d "$v/actions-runner" ] && data=$v; done
  [ -n "$data" ] && break
  [ "$i" = 10 ] && for dsk in $(diskutil list | awk '/^\/dev\/disk/ {print $1}'); do diskutil mountDisk "$dsk" >/dev/null 2>&1; done
  sleep 0.5
done
echo "data volume: ${data:-none} (after $i polls)"; ls /Volumes
for d in ${data:+$data/work} /private/var/tmp /tmp; do mkdir -p "$d/uvm-w" 2>/dev/null && touch "$d/uvm-w/x" 2>/dev/null && { work=$d/uvm-w; break; }; done
if [ -z "$work" ] && command -v mount_tmpfs >/dev/null; then
  mkdir -p /private/tmp/uvm-w 2>/dev/null; mount_tmpfs -s 2048m /private/tmp/uvm-w && work=/private/tmp/uvm-w; fi
echo "work dir: ${work:-none}"
export HOME=${work:-/tmp} TMPDIR=${work:-/tmp}/
step network; ifconfig -a
step tools
for t in sh bash zsh perl python3 ruby curl tar git xcodebuild xcrun clang make ssh rsync hdiutil diskutil installer softwareupdate codesign security; do
  p=$(command -v $t 2>/dev/null); echo "$t: ${p:-missing}"; done
xcode-select -p 2>&1 | head -1
git --version 2>&1 | head -2
step dyld; ls -la /System/Library/dyld /System/Cryptexes 2>&1 | head -20
step runner
r=${data:+$data/actions-runner}
if [ -n "$r" ] && [ -d "$r" ]; then
  cd $r
  ./bin/Runner.Listener --version 2>&1 | tail -5; echo "Runner.Listener rc=$?"
  for n in externals/node*/bin/node; do $n -e 'console.log("node", process.version, process.arch)' 2>&1 | tail -3; done
  RUNNER_ALLOW_RUNASROOT=1 ./config.sh --help 2>&1 | head -5
  RUNNER_ALLOW_RUNASROOT=1 ./run.sh 2>&1 | head -8
  cd /
else echo "no runner in image"; fi
step bash-job; bash -c 'set -e; echo hello from bash $BASH_VERSION; d=$(mktemp -d); echo x > $d/f; shasum -a 256 $d/f; tar czf $d/a.tgz -C $d f && ls -l $d' 2>&1
step volumes; diskutil list 2>&1 | head -40
for v in /Volumes/*; do
  [ -x "$v/uvm-run.sh" ] || continue
  step "run $v/uvm-run.sh"; "$v/uvm-run.sh" 2>&1; echo "uvm-run.sh rc=$?"
done
step done
echo "UVM-INIT done"
sync
halt -q 2>/dev/null || shutdown -h now
