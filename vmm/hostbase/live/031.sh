# The host's files: why the VM ends when process 1 becomes Apple's launchd, which works with recovery's. Kernel messages on, the tasks that launchd
# runs at its start, then the same with a few of them answered for. Four starts, no network.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; build || exit 1; "$B/mkbase.sh" rec > mkbase.log 2>&1 || { tail -20 mkbase.log; exit 1; }
unset NET; export LIMIT=60 BOOT_ARGS="serial=3 -v delay_above_gb=1 nbuf=1024 lq_nslots=2"; mkdir -p log
for t in live-2 small-2; do echo "== before, $t"; tail -4 log/vmm-$t.err | cut -c1-300; done
cat > tasks.py <<'P'
import plistlib, re, sys
data = open(sys.argv[1], "rb").read()
def show(p):
    for name, job in (p.items() if isinstance(p, dict) else []):
        jobs = job.items() if isinstance(job, dict) and all(isinstance(v, dict) for v in job.values()) else [(name, job)]
        for n, j in jobs:
            if isinstance(j, dict):
                print("  %-42s %s | %s" % (n, " ".join(map(str, j.get("ProgramArguments", [j.get("Program", "")])))[:90], " ".join(sorted(k for k in j if k not in ("ProgramArguments", "Program", "Label")))[:120]))
for m in re.finditer(rb"<\?xml", data):
    end = data.find(b"</plist>", m.start())
    try: show(plistlib.loads(data[m.start():end + 8]))
    except Exception as e: print("  not read:", str(e)[:80])
P
for f in /sbin/launchd "$(ls -d mnt/sbin/launchd 2> /dev/null)"; do [ -f "$f" ] && { echo "== $f"; lipo -thin x86_64 "$f" -output launchd.thin 2> /dev/null || cp "$f" launchd.thin; python3 tasks.py launchd.thin | sort -u | head -60; }; done
live() { "$H/hostbase.sh" live "$VMDIR"; }
rec() { "$B/direct-boot.sh" rec/disk.img "$VMDIR"; }
over() { boot $1 ${1%%-*} | grep ROW | cut -c1-60; local n; n=$(wc -c < "vm-$1/serial.log"); python3 "$B/uvmctl.py" --vsock "vm-$1" exec --timeout 25 -- /bin/sh -c 'kill -USR1 1; sleep 12; ps ax -o pid,ppid,comm | head -30' 2>&1 | sed "s/^/$1: /" | cut -c1-160
  tail -c +$n "vm-$1/serial.log" | tr -d '\r' | grep -v "^$" | cut -c1-240 | head -90; echo "-- $1: $(tail -2 "vm-$1/vmm.err" | tr '\n' ' ' | cut -c1-300)"; cp "vm-$1/serial.log" "log/serial-over-$1.log"; down $1; }
over live-1; over rec-1
