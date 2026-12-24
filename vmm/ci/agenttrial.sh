#!/bin/bash
# One timed boot with the guest agent: agenttrial.sh TAG [VAR=VALUE]... (vm-up.sh settings).
# Prints one row, in seconds from VMM start on the host clock: first firmware output,
# kernel banner, process 1 being loaded, the agent's ready line, the first command
# answered (both over vsock); then the guest's own marks, in seconds of kernel uptime.
here=$(cd "$(dirname "$0")" && pwd)
tag=$1; shift
export VMDIR=${VMDIR:-${OUT:-$PWD/out}/vm}
mkdir -p "$VMDIR"; "$here/vm-down.sh" > /dev/null 2>&1
rm -f "$VMDIR/serial.log" "$VMDIR/t0" "$VMDIR/cmd.t" "$VMDIR/ready.json"
( until [ -s "$VMDIR/ready.json" ]; do sleep 0.02; done
  sudo python3 "$here/uvmctl.py" --vsock "$VMDIR" exec -- /usr/bin/true && python3 -c 'import time; print(time.time())' > "$VMDIR/cmd.t" ) 2>/dev/null &
w=$!
env WAIT=agent FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W PID1=uvm "$@" "$here/vm-up.sh" > "$VMDIR/vm-up.out" 2>&1
[ -s "$VMDIR/ready.json" ] || { echo "$tag: not ready"; tail -5 "$VMDIR/vm-up.out"; }
for i in $(seq 50); do kill -0 $w 2>/dev/null || break; sleep 0.2; done
kill $w 2>/dev/null; wait $w 2>/dev/null
mkdir -p "${LOGDIR:-log}"; cp "$VMDIR/serial.log" "${LOGDIR:-log}/serial-$tag.log" 2>/dev/null
marks=$(sudo python3 "$here/uvmctl.py" --vsock "$VMDIR" exec --timeout 20 -- /bin/sh -c 'cd /var/run; cat uvm-init.txt; for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do [ -s uvm-net.txt ] && [ -s uvm-disks.txt ] && break; sleep 0.5; done; echo net $(cat uvm-net.txt); echo disk $(cut -d" " -f3 uvm-disks.txt)' 2>/dev/null | tr '\n' ' ')
cp "$VMDIR/serial.log" "${LOGDIR:-log}/serial-$tag.log" 2>/dev/null
python3 - "$tag" "$VMDIR" "$*" "$marks" <<'P'
import json, os, re, sys
tag, d, env, marks = sys.argv[1:]
def read(name):
    try: return open(os.path.join(d, name)).read()
    except OSError: return ""
t0 = float(read("t0") or 0)
rx = {"fw": r".", "kernel": r"Darwin Kernel Version", "load1": r"load_init_program"}
got = {}
for raw in read("serial.log").splitlines():
    p = raw.strip().split(" ", 1)
    try: t = float(p[0])
    except ValueError: continue
    for k, r in rx.items():
        if k not in got and len(p) > 1 and re.search(r, p[1]): got[k] = t
try:
    ready = json.loads(read("ready.json").splitlines()[0])
    got["ready"] = ready["t"]
except (ValueError, IndexError, KeyError): ready = {}
if read("cmd.t"): got["cmd"] = float(read("cmd.t")) - t0
row = " ".join("%6s" % ("%.2f" % got[k] if k in got else "-") for k in ("fw", "kernel", "load1", "ready", "cmd"))
g = ready.get("guest", ready)
up = " ".join("%s %.2f" % (k[:-2], g[k] / 1e9) for k in ("startNs", "listenNs", "nowNs") if k in g)
print("ROW %-14s %s | guest: %s %s | %s" % (tag, row, marks, up, env))
P
