# What the kernel does in the 0.4 s of the first "writable".
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
pkill -f uvm-vmm-core; none_runs; k=an; w=/usr/local/uvm/uvm-init
make -s -C "$W/vmm/guest" build/ktrace
MORE_BOOT_ARGS="trace=1000000 trace_typefilter=C3,C4,S0140" boot $k "$B/uvm-start" base/disk.img vm-$k | grep ROW | cut -c1-40
python3 "$B/uvmctl.py" --vsock vm-$k put "$W/vmm/guest/build/ktrace" /private/tmp/ktrace
guest $k "chmod 755 /private/tmp/ktrace; $w writable /src; /private/tmp/ktrace > /private/tmp/trace.txt; wc -l /private/tmp/trace.txt"
guest $k "cat /private/tmp/trace.txt" > trace.txt
"$B/direct-boot.sh" --stop vm-$k > /dev/null 2>&1; none_runs
python3 - <<'P'
import collections
rows = [l.rstrip("\n").split(None, 3) for l in open("trace.txt")]
rows = [(float(r[0]), r[1], r[2] + " " + r[3]) for r in rows if len(r) == 4]
at = [i for i, r in enumerate(rows) if "040c029c start" in r[2]]
if not at: raise SystemExit("no mount in the trace")
i = at[-1]; t, thread = rows[i][0], rows[i][1]
j = next(k for k in range(i, len(rows)) if rows[k][1] == thread and "040c029c end" in rows[k][2])
print("mount: %.1f ms, %d events" % (rows[j][0] - t, j - i))
kinds = collections.Counter(); 
for r in rows[i:j]:
    w = r[2].split(); c = next((x for x in w if len(x) == 8 and all(h in "0123456789abcdef" for h in x)), w[1]); kinds[c] += 1
print(kinds.most_common(14))
last = t
for r in rows[i:j + 1]:
    if r[1] == thread or " 0302" in r[2]:
        if r[0] - last > 3 or r[1] == thread and " 0140" not in r[2]: print("%8.1f +%.1f %s" % (r[0] - t, r[0] - last, r[2][:110]))
        last = r[0]
P
