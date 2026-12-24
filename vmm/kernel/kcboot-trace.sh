#!/bin/bash
# Where the direct kernel boot (kcboot) stops: our kernel with patch 0100, which prints each step of
# OSKext::removeKextBootstrap and ml_static_mfree and, every 5 s, what every kernel thread waits for,
# in a collection with all the drivers of the recovery's own.
# Usage: kcboot-trace.sh (in the output directory, with KDKROOT set and WORK as for build-xnu.sh)
set -uo pipefail
K=$(cd "$(dirname "$0")" && pwd); ci=$K/../ci; export VMDIR=$PWD/vm; mkdir -p kc log
VARIANT=trace PATCHES=$(echo "$K"/patches/0100-*.patch) "$K/build-xnu.sh" fetch deps headers kernel > kernel-trace.txt 2> log/xnu-build-trace.txt ||
  { tail -30 log/xnu-build-trace.txt | cut -c1-300; exit 1; }
kernel=$(sed -n 's/^KERNEL=\([^ ]*\).*/\1/p' kernel-trace.txt); tail -1 "$WORK/logs/times.log"
"$ci/vm-down.sh"
[ -f vm/uvmrec.cdr ] || { echo "no recovery disk: boot once with vm-up.sh first"; exit 1; }
[ -f kc/apple.kc ] || "$K/kc.sh" get vm/uvmrec.cdr kc/apple.kc
python3 "$K/kcinfo.py" kc/apple.kc --names | awk '/^  com\./ {print $1}' | grep -vE '^com\.apple\.(kernel|kpi\.)' > kc/apple-names.txt
python3 "$K/kcset.py" "$KDKROOT" kc/apple-names.txt --out kc/full.txt | grep -E "MISSING|in all"
for try in $(seq 12); do
  "$K/mkkc.sh" "$kernel" kc/full.txt kc/trace.kc > log/mkkc-trace.txt 2>&1 && break
  bad=$(grep -oE "Could not use '[^']+'" log/mkkc-trace.txt | cut -d"'" -f2 | sort -u)
  [ -n "$bad" ] || { cut -c1-300 log/mkkc-trace.txt | head -30; exit 1; }
  echo "left out:" $bad
  for b in $bad; do grep -vxF "$b" kc/full.txt > kc/full.new; mv kc/full.new kc/full.txt; done
done
[ -s kc/trace.kc ] || exit 1
python3 "$K/kcinfo.py" kc/trace.kc | head -1
show() {
  local s=log/serial-$1.log n=${2:-260}
  python3 - "$s" "$K/../tools/kcsym.py" kc/trace.kc > "log/named-$1.txt" <<'P'
import re, subprocess, sys
log = open(sys.argv[1], errors="replace").read().splitlines()
rx = re.compile(r"(UVM   |event |cont )(ffffff80[0-9a-f]{8})")
addrs = sorted({"0x" + m.group(2) for l in log for m in rx.finditer(l)})
names = {}
if addrs:
    for l in subprocess.run([sys.executable, *sys.argv[2:4], *addrs], capture_output=True, text=True).stdout.splitlines()[1:]:
        k, _, v = l.partition(": "); names[k[2:]] = v.rsplit(", ", 1)[-1]
for l in log:
    print(rx.sub(lambda m: m.group(1) + names.get(m.group(2), m.group(2)), l)[:230])
P
  grep -anE "UVM |Jettison|panic\(cpu|Copyright|load_init_program|kernel_bootstrap: (OSKext|machine_lockdown)" "log/named-$1.txt" | grep -vE "UVM (  |thread [0-9]+ state)" | head -"$n"
  echo "-- the boot thread, each round"; grep -aA24 "(boot) state" "log/named-$1.txt" | grep -aE "\(boot\)|UVM   " | head -100
  echo "-- last lines"; tail -5 "$s" | cut -c1-190
}
direct="PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W BOOT_TIMEOUT=75 KCBOOT=1"
debug="serial=3 debug=0x8 startup_debug=1"
cp kc/boot-uuid vm/boot-uuid; cp kc/trace.kc vm/boot.kc
"$ci/trial.sh" kcboot-trace $direct BOOT_ARGS="$debug"; show kcboot-trace
"$ci/trial.sh" kcboot-trace-keepsyms $direct BOOT_ARGS="$debug keepsyms=1"; show kcboot-trace-keepsyms 120
rm -f vm/boot.kc vm/boot-uuid; "$ci/vm-down.sh"; "$K/kc.sh" put vm/uvmrec.cdr kc/trace.kc > /dev/null
"$ci/trial.sh" bootefi-trace PID1=1 FB=0 NET=1 VSOCK=1 SMC=1 VMM_FLAGS=-W BOOT_TIMEOUT=100 BOOT_ARGS="$debug"; show bootefi-trace 120
"$ci/vm-down.sh"; "$K/kc.sh" put vm/uvmrec.cdr kc/apple.kc > /dev/null
