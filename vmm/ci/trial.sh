#!/bin/bash
# One timed boot for the before/after table: trial.sh TAG [VAR=VALUE]... (vm-up.sh settings).
# Prints one row: times from VMM start, on the host clock, of the first firmware
# output, the kernel banner, process 1's first line, the serial shell, and the first
# answer over vsock (when the VM has VSOCK=1 and the image runs vsockd.pl).
here=$(cd "$(dirname "$0")" && pwd)
tag=$1; shift
VMDIR=${VMDIR:-${OUT:-$PWD/out}/vm}; mkdir -p "$VMDIR"
"$here/vm-down.sh" > /dev/null 2>&1
rm -f "$VMDIR/t0" "$VMDIR/vsock.t"
( until [ -S "$VMDIR/vsock/connect" ] && [ -f "$VMDIR/t0" ]; do sleep 0.05; done
  sudo python3 "$here/vsock.py" -d "$VMDIR" -w 240 'echo' > /dev/null 2>&1 &&
    python3 -c 'import time; print(time.time())' > "$VMDIR/vsock.t" ) &
w=$!
env "$@" BOOT_TIMEOUT=${BOOT_TIMEOUT:-240} "$here/vm-up.sh" > "$VMDIR/vm-up.out" 2>&1
python3 -c 'import time; print(time.time())' > "$VMDIR/ready.t"
for i in $(seq 100); do [ -f "$VMDIR/vsock.t" ] || ! kill -0 $w 2>/dev/null && break; sleep 0.2; done
kill $w 2>/dev/null; sudo pkill -f "vsock.py -d $VMDIR -w" 2>/dev/null
mkdir -p "${LOGDIR:-log}"; cp "$VMDIR/serial.log" "${LOGDIR:-log}/serial-$tag.log"
if ! grep -q "UVM-SHELL ready" "$VMDIR/serial.log"; then
  { cat "$VMDIR/vm-up.out" "$VMDIR/vmm.err"; sudo cat "$VMDIR/vmm-sample.txt"; } 2>/dev/null | head -c 200000 > "${LOGDIR:-log}/noshell-$tag.txt"
fi
sudo rm -f "$VMDIR/vmm-sample.txt"
python3 - "$tag" "$VMDIR" "$*" <<'P'
import os, re, sys
tag, d, env = sys.argv[1:]
t0 = float(open(os.path.join(d, "t0")).read())
def rel(name):
    try: return "%6.1f" % (float(open(os.path.join(d, name)).read()) - t0)
    except Exception: return "     -"
marks = {"fw": r".", "kernel": r"Darwin Kernel Version", "pid1": r"UVM-PID1 up|load_init_program", "init": r"UVM-INIT pid", "shell": r"UVM-SHELL ready"}
got = {}
for raw in open(os.path.join(d, "serial.log"), errors="replace"):
    p = raw.strip().split(" ", 1)
    try: t = float(p[0])
    except ValueError: continue
    for k, rx in marks.items():
        if k not in got and len(p) > 1 and re.search(rx, p[1]): got[k] = t
row = " ".join("%6s" % ("%.1f" % got[k] if k in got else "-") for k in marks)
print("ROW %-16s %s vsock %s  | %s" % (tag, row, rel("vsock.t"), env))
P
