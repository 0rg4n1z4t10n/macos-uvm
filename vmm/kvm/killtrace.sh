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
# trial NAME KIND SCRIPT: the signals sent to uvm-start and to the VMM while SCRIPT runs, with the seconds since its start, and what is left after it.
n=0
trial() {
  n=$((n + 1)); local t=$W/$n; mkdir "$t"; echo "== $1"; echo "$2" > "$W/kind"; : > "$W/pids"
  strace -f -qq -ttt -e trace=kill,tgkill,tkill,pidfd_send_signal -e signal=none -o "$t/trace" bash -c "$3; echo \"status \$?\"; date +%s.%N > $t/done" > "$t/out" 2>&1 & local s=$! began; began=$(date +%s.%N)
  for _ in $(seq 220); do [ -s "$t/done" ] && break; sleep 0.5; done; [ -s "$t/done" ] || echo "   NOT OVER after 110 s"
  tail -5 "$t/out" | cut -c1-200 | sed 's/^/   said: /'
  python3 - "$W/pids" "$t/trace" "$began" <<'P'
import re, sys
names = {}
for i, line in enumerate(open(sys.argv[1]), 1):
    a, b = line.split(); names[a], names[b] = f"uvm-start {i}", f"VMM {i}"
for line in open(sys.argv[2], errors="replace"):
    m = re.match(r"(\d+) +([\d.]+) kill\((\d+), (SIG\w+)\)", line)
    if m and m[3] in names: print("   %5.1f s: %s to %s, from %s" % (float(m[2]) - float(sys.argv[3]), m[4], names[m[3]], names.get(m[1], "uvm")))
P
  while read -r start vmm; do echo "   then: uvm-start $(alive "$start"), VMM $(alive "$vmm")"; done < "$W/pids"
  "$uvm" ps -a 2>&1 | tail -n +2 | cut -c1-60 | sed 's/^/   uvm ps: /'
  kill -9 $s $(tr '\n' ' ' < "$W/pids") $(cat /tmp/uvm-0/*/backend.pid 2> /dev/null) 2> /dev/null; pkill -9 -f "$W/[a-z]*.py"; pkill -9 -f "agent-linux agent"; pkill -9 -x sleep; wait $s 2> /dev/null; sleep 1
  "$uvm" rm -f a > /dev/null 2>&1; rm -rf /tmp/uvm-0 "$UVM_HOME/instances/a"
}
export uvm; run='"$uvm" run -d --name a local/x:1';
owner='$(cat /tmp/uvm-0/*/backend.pid | head -1)'
trial "uvm kill" vmm "$run; \"\$uvm\" kill a"
trial "uvm stop" vmm "$run; \"\$uvm\" stop a"
trial "uvm rm -f" vmm "$run; \"\$uvm\" rm -f a"
trial "uvm run --rm, its command ends" vmm "\"\$uvm\" run --rm --name a local/x:1 -- true"
trial "uvm run --rm, Ctrl-C" vmm "(\"\$uvm\" run --rm --name a local/x:1 -- sleep 30 & p=\$!; sleep 4; kill -INT \$p; wait \$p)"
trial "the guest never answers" silent "UVM_START_TIMEOUT=3 $run"
trial "uvm kill, a VMM that ignores the power-off" stuck "$run; \"\$uvm\" kill a"
trial "uvm stop -t 2, a VMM that ignores the power-off" stuck "$run; \"\$uvm\" stop -t 2 a"
trial "the guest never answers, and the VMM ignores the power-off" silentstuck "UVM_START_TIMEOUT=3 $run"
trial "uvm's own process for the VM is killed, then uvm kill, then the next start" vmm "$run; kill -9 $owner; sleep 1; \"\$uvm\" kill a; ps -axo pid,args | grep '[v]mm.py' | grep -v 'uvm-start\|bash' | sed 's/^/left: /' | cut -c1-90; \"\$uvm\" start a; \"\$uvm\" kill a"
rm -rf "$W" "$UVM_HOME"
