# What the first command costs with the signature in two parts and the kernel change (new) against one part (code): nine starts each in turns, `true` as the command. 234 on 51727728503 had five rounds, also with commands held.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; . "$W/vmm/live/bases.sh"; base hfslater; base hfscode code
k=(new code); n=2; mv log/rows.txt log/rows-before.txt 2> /dev/null
for r in 0 1 2 3 4 5 6 7 8 9; do for ((i = 0; i < n; i++)); do
  v=${k[$(((i * (r % 2 ? 1 : n - 1) + r) % n))]}; HFS=hfslater; a=""; [ $v != hold ] || a=" uvm.hold=1"; [ $v != code ] || HFS=hfscode
  BOOT_ARGS="$KCARGS$a" one hfs-$v-$r | grep ROW | cut -c1-200; [ $r != 0 ] || grep -h "commands wait" vm-hfs-$v-$r/vmm.err; down hfs-$v-$r; rm -f "vm-hfs-$v-$r/boot.kc"
done; done
python3 - <<'P'
import re, statistics as s
rows = {}
for l in open("log/rows.txt"):
    m = re.match(r"ROW hfs-(new|hold|code)-([1-9]) +(\S+) (\S+) (\S+) .*process-1 (\S+)", l)
    if m and m[4] != "-": rows.setdefault(m[1], {})[int(m[2])] = float(m[5])
for k, v in rows.items(): print("VMM START TO THE FIRST COMMAND %-5s n %d median %.2f mean %.2f min %.2f max %.2f" % (k, len(v), s.median(v.values()), s.mean(v.values()), min(v.values()), max(v.values())))
for k in ("hold", "new"):
    d = [rows[k][r] - rows["code"][r] for r in rows.get(k, {}) if r in rows.get("code", {})]
    if d: print("%s against code, pair by pair: median %+.2f, quicker in %d of %d" % (k, s.median(d), sum(x < 0 for x in d), len(d)))
P
