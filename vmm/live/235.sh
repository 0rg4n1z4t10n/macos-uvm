# What the first command costs: the signature in two parts with the kernel change (new) and with commands held (hold), and in one part (code). Nine starts each in turns, `true` as the command.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 nbuf=2048"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"; export WARM=$W/vmm/guest/warm/24H241.txt
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
withjobs() { sudo env KEEP='^nothing$' "$W/vmm/recovery/jobs.sh" "$PWD/mnt" jobs > jobs.spec; EXTRA=$PWD/jobs.spec hfsimage "$1"; }
[ -f hfslater/disk.img ] || mounted withjobs hfslater; [ -f hfscode/disk.img ] || CACHE_HASHES=code mounted withjobs hfscode; cat hfs{later,code}/disk.img > /dev/null
k=(new hold code); n=3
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
