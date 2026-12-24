#!/bin/bash
# trial.sh plus the VMM's boot timeline: fwtrial.sh TAG [VAR=VALUE]...
# Prints trial.sh's row and one with the firmware's marks (ms from VM start).
here=$(cd "$(dirname "$0")" && pwd)
VMDIR=${VMDIR:-${OUT:-$PWD/out}/vm}
"$here/trial.sh" "$@" UVM_VMM_TIMELINE=1 2>&1 | grep -v Terminated
cp "$VMDIR/vmm.err" "${LOGDIR:-log}/vmm-$1.err"
python3 - "$1" "$VMDIR/vmm.err" "$VMDIR/serial.log" <<'P'
import re, sys
tag, err, ser = sys.argv[1:]
seen = []
for l in open(err, errors="replace"):
    m = re.search(r"uvm-time: +([0-9.]+) (.*)", l)
    if not m: continue
    e = m.group(2)
    k = re.match(r"mark (\w+)", e)
    if k and k.group(1) not in ("DRVS", "DRVE"): seen.append((k.group(1), float(m.group(1))))
    elif not k and re.search(r"first vCPU|first vcpu", e): seen.append(("VCPU", float(m.group(1))))
out, names = [], set()
for n, t in seen:
    if n in names: continue
    names.add(n); out.append("%s=%.0f" % (n, t))
for l in open(ser, errors="replace"):
    for n, rx in (("EBVER", "EB.VERSION"), ("LKC", "LKC.R.2"), ("LKFS", "LD.LKFS"), ("XNU", "Darwin Kernel Version")):
        if n not in names and re.search(rx, l):
            names.add(n); out.append("%s=%.0f" % (n, float(l.split()[0]) * 1000))
print("MARKS %-14s %s" % (tag, " ".join(out)))
P
