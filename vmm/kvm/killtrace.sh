#!/bin/bash
# Which signals reach the VMM when uvm ends a VM: the real uvm on Linux, with stand-ins for uvm-start (which passes signals on to its child, as
# vmm/tools/uvm-start.c does) and for the VMM (scripts/test-ports-start.py). Usage: killtrace.sh UVM-TREE, as root; needs strace and UVM_GUEST_AGENT.
set -u
tree=$(cd "$1" && pwd); uvm=$tree/.build/debug/uvm
export W=$(mktemp -d /tmp/kt.XXXX) UVM_HOME=$(mktemp -d /tmp/kh.XXXX) UVM_WORK_DISK=0
cp "$tree/scripts/test-ports-start.py" "$W/vmm.py"
sed 's/^    signal.signal(s, off)$/    signal.signal(s, signal.SIG_IGN)/' "$W/vmm.py" > "$W/stuck.py"
sed 's/^agent = .*/agent = subprocess.Popen(["sleep", "1000"])/' "$W/vmm.py" > "$W/silent.py"
sed 's/^agent = .*/agent = subprocess.Popen(["sleep", "1000"])/' "$W/stuck.py" > "$W/silentstuck.py"
cat > "$W/uvm-start" <<'P'
#!/usr/bin/env python3
import os, signal, subprocess, sys
kind = open(os.environ["W"] + "/kind").read().strip()
p = subprocess.Popen([sys.executable, os.environ["W"] + "/" + kind + ".py", *sys.argv[1:]], pass_fds=[int(os.environ["EVENTS_FD"])])
open(sys.argv[2] + "/uvm-vmm.pid", "w").write("%d\n" % p.pid)
open(os.environ["W"] + "/pids", "a").write("%d %d\n" % (os.getpid(), p.pid))
for s in (signal.SIGTERM, signal.SIGQUIT, signal.SIGINT, signal.SIGHUP):
    signal.signal(s, lambda n, _: p.send_signal(n))
sys.exit(p.wait())
P
chmod +x "$W/uvm-start"; export UVM_START=$W/uvm-start
d=$UVM_HOME/new; mkdir -p "$d/boot"; truncate -s 1M "$d/disk.img"; echo kc > "$d/boot/boot.kc"; echo uuid > "$d/boot/boot-uuid"
echo '{"arch":"amd64","agent":true,"defaultUser":"root","memorySize":1073741824,"cpuCount":1,"base":{"kind":"apple-recovery","sha256":"00","size":1,"recipe":"r","layout":"hfs-kcboot"}}' > "$d/config.json"
"$uvm" import "$d" local/x:1 || exit 1
alive() { case $(ps -o stat= -p "$1" 2> /dev/null) in ''|Z*) echo ended ;; *) echo "STILL RUNNING" ;; esac; }
# trial NAME KIND SCRIPT: the signals sent to uvm-start and to the VMM while SCRIPT runs, and what is left of the VMM after it.
trial() {
  echo "== $1"; echo "$2" > "$W/kind"; : > "$W/pids"; local began=$SECONDS
  strace -f -qq -s 200 -e trace=kill,tgkill,tkill,pidfd_send_signal -e signal=none -o "$W/trace" bash -c "$3" > "$W/out" 2>&1 & local s=$!
  for _ in $(seq 120); do [ -e "$W/done" ] && break; sleep 0.5; done; rm -f "$W/done"
  tail -4 "$W/out" | cut -c1-200 | sed 's/^/   said: /'
  while read -r start vmm; do
    grep -aoE "kill\($start, SIG[A-Z]+\)" "$W/trace" | sort | uniq -c | sed 's/^/   to uvm-start: /'
    grep -aoE "kill\($vmm, SIG[A-Z]+\)" "$W/trace" | sort | uniq -c | sed 's/^/   to the VMM:   /'
    echo "   after $((SECONDS - began)) s: uvm-start $(alive "$start"), VMM $(alive "$vmm")"
  done < "$W/pids"
  "$uvm" ps -a 2>&1 | tail -n +2 | cut -c1-120 | sed 's/^/   uvm ps: /'
  [ "${4:-}" = keep ] || { while read -r start vmm; do kill -9 "$start" "$vmm"; done < "$W/pids"; pkill -9 -x sleep; pkill -9 -f "$W/"; } 2> /dev/null
  wait $s 2> /dev/null
}
export uvm; run='"$uvm" run -d --name a local/x:1'; end='; echo "status $?"; touch "$W/done"'; rm='"$uvm" rm -f a > /dev/null 2>&1;'
owner='$(cat /tmp/uvm-0/*/backend.pid | head -1)'
trial "uvm kill" vmm "$run; \"\$uvm\" kill a$end"
trial "uvm stop" vmm "$rm $run; \"\$uvm\" stop a$end"
trial "uvm rm -f" vmm "$rm $run; \"\$uvm\" rm -f a$end"
trial "uvm run --rm, its command ends" vmm "$rm \"\$uvm\" run --rm --name a local/x:1 -- true$end"
trial "uvm run --rm, Ctrl-C" vmm "$rm (\"\$uvm\" run --rm --name a local/x:1 -- sleep 30 & p=\$!; sleep 4; kill -INT \$p; wait \$p)$end"
trial "the guest never answers" silent "$rm UVM_START_TIMEOUT=3 $run$end"
trial "uvm kill, a VMM that ignores the power-off" stuck "$rm $run; \"\$uvm\" kill a$end"
trial "uvm stop -t 2, a VMM that ignores the power-off" stuck "$rm $run; \"\$uvm\" stop -t 2 a$end"
trial "the guest never answers, and the VMM ignores the power-off" silentstuck "$rm UVM_START_TIMEOUT=3 timeout 50 $run$end"
trial "uvm's own process for the VM is killed, then uvm kill, then the next start" vmm "$rm $run; kill -9 $owner; sleep 1; \"\$uvm\" kill a; ps -axo pid,args | grep '[v]mm.py' | sed 's/^/left: /' | cut -c1-90; $run; \"\$uvm\" start a; \"\$uvm\" kill a$end"
rm -rf "$W" "$UVM_HOME"
