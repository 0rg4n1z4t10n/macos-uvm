# macOS 26 with the library cache's signature in two parts, now that the VMM finds the shared region's flag in 26's kernel (no_enforcement_in_place in kcboot.c), against one
# part: the host's files and recovery, four starts each in turns, and 40 programs at once three times. No network.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; beacon; build || exit 1; sw_vers | tail -2 | tr '\n' ' '; unset NET; export LIMIT=60 UVM_VMM_WATCH=kernproc,rootvnode WARM=/nowhere; mkdir -p log; rm -f log/rows.txt
for h in code later; do CACHE_HASHES=$h "$H/hostbase.sh" map > /dev/null 2>&1; done
hostone() { CACHE_HASHES=code "$H/hostbase.sh" live "$VMDIR"; }
hosttwo() { CACHE_HASHES=later "$H/hostbase.sh" live "$VMDIR"; }
recone() { "$B/direct-boot.sh" rec-code/disk.img "$VMDIR"; }
rectwo() { "$B/direct-boot.sh" rec-later/disk.img "$VMDIR"; }
once() { boot "$1" "${1%%-*}" | cut -c1-200; [ -s "vm-$1/ready.json" ] || { tail -c 1500 "vm-$1/vmm.err"; tail -c 1500 "vm-$1/serial.log" | tr -d '\r'; }; grep -h "commands wait\|signature" "vm-$1/vmm.err" | sort | uniq -c; down "$1"; }
medians() { python3 - <<'P'
import re, statistics as s
t = {}
for l in open("log/rows.txt"):
    m = re.match(r"ROW (\w+)-\d+ +(\S+) (\S+)", l)
    if m and "-" not in m.groups()[1:]: t.setdefault(m[1], []).append((float(m[2]), float(m[3])))
for k, v in sorted(t.items()): print("MEDIAN %-8s ready %.2f, first command %.2f s of %d" % (k, s.median(x[0] for x in v), s.median(x[1] for x in v), len(v)))
P
}
for i in 1 2 3 4; do once hosttwo-$i; once hostone-$i; done; medians
printf 'file\t%s\t/usr/local/uvm/early\t755\n' "$W/vmm/guest/build/early" > early.spec
for r in 1 2 3; do EXTRA=$PWD/early.spec WEB="/usr/local/uvm/early $r" boot hosttwo-e$r hosttwo | cut -c1-120; tail -1 vm-hosttwo-e$r/ready.json | cut -c1-500
  guest hosttwo-e$r "dmesg | grep -c 'sending SIGKILL'; dmesg | grep -i 'cs_invalid\|CODE SIGNING' | cut -c1-160 | sort | uniq -c | head -8"; down hosttwo-e$r; done
for h in code later; do [ -f rec-$h/disk.img ] || CACHE_HASHES=$h "$B/mkbase.sh" rec-$h > mkbase-$h.log 2>&1 || tail -20 mkbase-$h.log; done
for i in 1 2 3 4; do once rectwo-$i; once recone-$i; done; medians
