# UVM_VMM_RTC_UIP=1 ("update in progress" on every other read of RTC register A; macOS read it some 1,000 times a boot in
# 088, as if waiting for it to rise) against without, three starts each in turns, with each start's exits and CMOS reads.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; build || exit 1
cc -O2 -Wall -Wextra -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c" || exit 1
guard
"$B/get-basesystem.sh"
"$B/mkbase.sh" base > mkbase.log 2>&1; grep -a "made in" mkbase.log | cut -c1-80
export NETKEY=$KEY NET=1
VMM_CORE=/usr/bin/true FOREGROUND=1 "$B/direct-boot.sh" base/disk.img vm-prep > /dev/null 2>&1
one() {
  local k=$1
  guard
  case $k in
    uip-*) UVM_VMM_RTC_UIP=1 boot "$k" "$B/uvm-start" base/disk.img "vm-$k" ;;
    plain-*) boot "$k" "$B/uvm-start" base/disk.img "vm-$k" ;;
  esac
  if [ -s "vm-$k/ready.json" ]; then
    sudo pkill -INFO -x uvm-vmm-core; sleep 1
    grep -a "^uvm-vmm: vcpu" "vm-$k/vmm.err" > "log/exits-$k.txt"
    awk -v k="$k" '/exits=/ {n += substr($3, 7)} /cmos bank 0/ {for (i = 1; i <= NF; i++) if ($i ~ /^0xa=/) a += substr($i, 5)} END {print "EXITS " k " all " n " cmos-a " a + 0}' "log/exits-$k.txt" | tee -a log/rows.txt
  fi
  down "$k"
}
one plain-1; one uip-1; one uip-2; one plain-2; one plain-3; one uip-3
python3 - <<'P'
rows = [l.split() for l in open("log/rows.txt")]
for k in ("plain", "uip"):
    v = [float(r[3]) for r in rows if r and r[0] == "ROW" and r[1].startswith(k + "-") and r[3] != "-"]
    a = [r[5] for r in rows if r and r[0] == "EXITS" and r[1].startswith(k + "-")]
    print("%s: first command %s, average %.2f s over %d; register A reads %s" % (k, " ".join("%.2f" % x for x in v), sum(v) / len(v) if v else 0, len(v), a))
P
