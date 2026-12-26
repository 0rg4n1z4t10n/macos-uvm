# macOS 26: live mode against recovery, in turns, with and without a list of what to read ahead made for this build (vmm/ci/warmlist.sh). Sixteen starts, no network.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; beacon; build || exit 1; sw_vers | tail -2 | tr '\n' ' '; sysctl -n machdep.cpu.brand_string hw.ncpu
[ -f rec/disk.img ] || "$B/mkbase.sh" rec > mkbase.log 2>&1 || { tail -20 mkbase.log; exit 1; }
grep -o '"build": "[^"]*"\|"macOS": "[^"]*"\|"cache_hashes": "[^"]*"' rec/image.json | tr '\n' ' '; for k in rec/boot.kc.src rec/boot.kc; do [ -f $k ] && cmp $k "$HOSTKC" && echo "$k is the host's kernel"; done
unset NET; export LIMIT=60 UVM_VMM_WATCH=kernproc,rootvnode; mkdir -p log
live() { WARM=/nowhere "$H/hostbase.sh" live "$VMDIR"; }
warm() { WARM=$OUT/log/warm-host.txt "$H/hostbase.sh" live "$VMDIR"; }
rec() { "$B/direct-boot.sh" rec/disk.img "$VMDIR"; }
once() { boot "$1" "${1%%-*}" | cut -c1-230; [ -s "vm-$1/ready.json" ] || { tail -c 1500 "vm-$1/vmm.err"; tail -c 1500 "vm-$1/serial.log" | tr -d '\r'; }; down "$1"; }
cp "$W"/vmm/guest/warm/2[5-9]*.txt log/ 2> /dev/null; ( time base=$(WARM=/nowhere "$H/hostbase.sh" map) ) 2>&1 | grep real; base=$(WARM=/nowhere "$H/hostbase.sh" map 2> /dev/null); head -c 700 "$base/image.json"; echo
( time perl -e 'alarm 120; exec @ARGV' "$B/warmlist.sh" "$base" "$OUT/log/warm-host.txt" ) 2>&1 | tail -6 | cut -c1-200; [ -s log/warm-host.txt ] || cp "$W/vmm/guest/warm/24H241-host.txt" log/warm-host.txt
WARM=$OUT/log/warm-host.txt "$H/hostbase.sh" map > /dev/null 2>&1
for i in 1 2 3 4 5; do once live-$i; once warm-$i; once rec-$i; done
python3 - <<'P'
import re, statistics as s
t = {}
for l in open("log/rows.txt"):
    m = re.match(r"ROW (live|warm|rec)-\d+ +(\S+) (\S+)", l)
    if m and "-" not in m.groups()[1:]: t.setdefault(m[1], []).append((float(m[2]), float(m[3])))
for k, v in t.items(): print("MEDIAN %-5s ready %.2f, first command %.2f s of %d" % (k, s.median(x[0] for x in v), s.median(x[1] for x in v), len(v)))
P
