#!/bin/sh
# First program of the uvm recovery image, started by launchd in place of the
# Recovery app. In an image made with MODE=session it serves commands on the
# serial console at once (shell.sh); otherwise it reports what this environment
# offers, runs uvm-run.sh from each data volume, and powers off.
mkdir /tmp/uvm-init.lock 2>/dev/null || { echo "UVM-INIT pid $$: already running"; exit 0; }
[ -x /usr/local/uvm/vsockd.pl ] && /usr/bin/perl /usr/local/uvm/vsockd.pl > /dev/console 2>&1 < /dev/null &
# Without serial=N in the boot-args the kernel and launchd log to the screen,
# and we use the first serial port (COM1) ourselves.
case " $(sysctl -n kern.bootargs) " in
  *" serial="*) con=/dev/console ;;
  *) con=/dev/cu.serial1
     # this early in the boot the serial driver may not have made the device yet
     n=0; while [ ! -e "$con" ] && [ $n -lt 300 ]; do sleep 0.1; n=$((n + 1)); done
     stty -f "$con" raw -echo 115200 2>/dev/null
     ( : > "$con" ) 2>/dev/null || { rmdir /tmp/uvm-init.lock; exit 1; }
     exec > "$con" 2>&1
     echo "UVM-INIT waited $n x 0.1 s for $con" ;;
esac
export UVM_CONSOLE=$con
echo "UVM-INIT pid $$ up (parent $PPID)"
boot=$(sysctl -n kern.boottime | awk '{print $4}' | tr -d ,)
step() { echo "UVM-STEP +$(( $(date +%s) - boot ))s $*"; }
up() { echo "UVM-INIT up $(( $(date +%s) - boot )) s after kernel start"; }
up
# A data volume is one with uvm-session, uvm-run.sh or actions-runner/ on it;
# diskarbitrationd mounts it under /Volumes.
find_data() {
  i=0
  while [ $i -lt "${1:-240}" ]; do
    i=$((i + 1))
    for v in /Volumes/*; do
      [ -e "$v/uvm-run.sh" ] || [ -e "$v/uvm-session" ] || [ -d "$v/actions-runner" ] && { echo "$v"; return 0; }
    done
    sleep 0.5
  done
  return 1
}
if [ "$(cat /usr/local/uvm/mode 2>/dev/null)" = session ]; then
  ( d=$(find_data) && echo "UVM-INIT data volume $d at $(( $(date +%s) - boot )) s after kernel start" ||
      echo "UVM-INIT no data volume" ) &
  exec /bin/bash /usr/local/uvm/shell.sh
fi
data=$(find_data 120)
up
echo "UVM-INIT data volume: ${data:-none}"
work=""
for d in ${data:+$data/work} /private/var/tmp /tmp; do mkdir -p "$d" 2>/dev/null && touch "$d/.uvm-w" 2>/dev/null && { work=$d; break; }; done
export HOME=${work:-/tmp} TMPDIR=${work:-/tmp}/
echo "UVM-INIT work dir: ${work:-none}"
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
