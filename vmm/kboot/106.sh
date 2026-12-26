# The next total: today's defaults (product setup, six kernel cuts, the library cache's signature in two parts) through plain uvm-start,
# five starts on one Mac on a base made again, hostspeed and free memory before each.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; build || exit 1
cc -O2 -Wall -Wextra -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c" || exit 1
cc -O2 -o hostspeed "$W/vmm/tools/hostspeed.c" || exit 1
guard
"$B/get-basesystem.sh"
"$B/mkbase.sh" base > mkbase.log 2>&1; grep -a "made in" mkbase.log | cut -c1-80
export NETKEY=$KEY NET=1
VMM_CORE=/usr/bin/true FOREGROUND=1 "$B/direct-boot.sh" base/disk.img vm-prep > /dev/null 2>&1
for n in 1 2 3 4 5; do
  k=p$n; guard
  echo "HOST $k $(./hostspeed) free $(vm_stat | awk '/page size/ {p = $8} /Pages free/ {f = $3} END {printf "%d", f * p / 2^20}') MB" | tee -a log/rows.txt
  boot "$k" "$B/uvm-start" base/disk.img "vm-$k"
  [ -s "vm-$k/ready.json" ] && guest "$k" 'date -u; csrutil status 2>&1 | head -1' 2>&1 | tr '\n' ' ' | sed "s/^/GUEST $k host $(date -u +%H:%M:%S) /"; echo
  down "$k"
done
python3 - <<'P'
rows = [l.split() for l in open("log/rows.txt")]
for col, name in ((3, "from the command"), (4, "from the VMM")):
    v = sorted(float(r[col]) for r in rows if r and r[0] == "ROW" and r[col] != "-")
    print("%s: %s, median %s" % (name, " ".join("%.2f" % x for x in v), "%.2f" % v[len(v) // 2] if v else "-"))
P
