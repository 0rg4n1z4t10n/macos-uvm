#!/bin/bash
# trial.sh plus the VMM's boot timeline: fwtrial.sh TAG [VAR=VALUE]...
# Prints trial.sh's row and one with the firmware's marks (ms from VM start).
# With TOUCH=MB in its environment, also how long the booted guest takes to write that
# much fresh memory, twice, and what the VMM holds on the host.
here=$(cd "$(dirname "$0")" && pwd)
VMDIR=${VMDIR:-${OUT:-$PWD/out}/vm}
# The pause lets the session's log leave the Mac first: some Macs stop answering at a VM start.
echo "START $1 at $(date -u +%T)"; sleep 8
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
    for n, rx in (("EBVER", "EB.VERSION"), ("LKC", "LKC.R.2"), ("LKFS", "LD.LKFS"), ("XNU", "Darwin Kernel Version"), ("AMFI", "AMFI: queried"), ("AHCI", "initialized AHCI drive"), ("ROOT", "BSD root:")):
        if n not in names and re.search(rx, l):
            names.add(n); out.append("%s=%.0f" % (n, float(l.split()[0]) * 1000))
print("MARKS %-14s %s" % (tag, " ".join(out)))
P
[ -f "$VMDIR/vmm-silent.err" ] && {
  echo "SILENT $1: first start printed nothing, started again"; tail -40 "$VMDIR/vmm-silent.err" | cut -c1-400
  sed -n '/Call graph/,/Total number/p' "$VMDIR/vmm-silent.sample" | cut -c1-160 | head -70
}
[ -s "$VMDIR/serial.log" ] || {
  echo "SILENT $1: no output at all"; pgrep -fl build/uvm-vmm-core; tail -40 "$VMDIR/vmm.err" | cut -c1-400
  for p in $(pgrep -f build/uvm-vmm-core); do sudo sample "$p" 2 2>/dev/null | sed -n '/Call graph/,/Total number/p' | cut -c1-160 | head -70; done
}
[ -n "${TOUCH:-}" ] && pgrep -qf build/uvm-vmm-core && {
  core=$(pgrep -f build/uvm-vmm-core | head -1)
  for n in first again; do
    "$here/vmsh.py" -t 150 "TIMEFORMAT='TOUCH $1 $n $TOUCH MB %R s'; time perl -e '\$s = q(x) x ($TOUCH << 20)'" || echo "TOUCH $1 $n failed"
  done
  echo "HOST $1 rss $(ps -o rss= -p "$core" | awk '{printf "%d MB", $1 / 1024}'), wired $(vm_stat | awk '/wired/ {printf "%d MB", $4 * 4096 / 1048576}'), free $(vm_stat | awk '/Pages free/ {printf "%d MB", $3 * 4096 / 1048576}')"
}
true
