# The kernel thread's six cuts without READY and mbuf_pool=64 (CLOCK_LATER, KEEP_KLD, FRESH_PANIC, WHOLE_NEST, lq_nslots=2, nbuf=1024)
# against today's default, five rounds in turns through plain uvm-start. Then UVM_VMM_READY on top of the cuts, at the end of the
# session (098 lost its Mac at the first start that mapped the file): at 4 GB, then 2 GB, 8 GB, one and two processors (a first start
# that writes its file and a second that maps it). Each start shows the boot session, machine ID and time the guest sees.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; build || exit 1
cc -O2 -Wall -Wextra -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c" || exit 1
cc -O2 -o hostspeed "$W/vmm/tools/hostspeed.c" || exit 1
guard
"$B/get-basesystem.sh"
"$B/mkbase.sh" base > mkbase.log 2>&1; grep -a "made in" mkbase.log | cut -c1-80
export NETKEY=$KEY NET=1
VMM_CORE=/usr/bin/true FOREGROUND=1 "$B/direct-boot.sh" base/disk.img vm-prep > /dev/null 2>&1
host() {
  echo "LEFT $1 $(pgrep -lf 'uvm-vmm-core|uvm-start' | tr '\n' ';')"
  vm_stat | awk -v k="$1" '/page size/ {p = $8} /Pages free/ {f = $3} /occupied by compressor/ {c = $5} END {printf "MEM %s free %d MB compressed %d MB\n", k, f * p / 2^20, c * p / 2^20}'
  echo "HOST $1 $(./hostspeed)" | tee -a log/rows.txt
}
one() {
  local k=$1; shift
  guard; host "$k"
  ( for a in "$@"; do export "${a?}"; done; boot "$k" "$B/uvm-start" base/disk.img "vm-$k" )
  grep -a "kcboot: the\|kcboot: .*kept\|isn't kept" "vm-$k/vmm.err" | head -3
  [ -s "vm-$k/ready.json" ] && guest "$k" 'sysctl -n kern.bootsessionuuid; ioreg -rd1 -c IOPlatformExpertDevice | grep IOPlatformUUID; sysctl -n hw.ncpu hw.memsize; date -u' 2>&1 | tr '\n' ' ' | sed "s/^/ID $k host $(date -u +%H:%M:%S) guest /" | tee -a log/rows.txt; echo
  down "$k"
}
cut="UVM_VMM_CLOCK_LATER=1 UVM_VMM_KEEP_KLD=1 UVM_VMM_FRESH_PANIC=1 UVM_VMM_WHOLE_NEST=1"; args="BOOT_ARGS=serial=0 delay_above_gb=1 nbuf=1024 lq_nslots=2"
for r in 1 2 3 4 5; do
  if [ $((r % 2)) = 1 ]; then one base-$r; one cut-$r $cut "$args"; else one cut-$r $cut "$args"; one base-$r; fi
done
one first $cut "$args" UVM_VMM_READY=1
one ready-1 $cut "$args" UVM_VMM_READY=1; one ready-2 $cut "$args" UVM_VMM_READY=1
one 2g-a MEM=2G $cut "$args" UVM_VMM_READY=1; one 2g-b MEM=2G $cut "$args" UVM_VMM_READY=1
one 8g-a MEM=8G $cut "$args" UVM_VMM_READY=1; one 8g-b MEM=8G $cut "$args" UVM_VMM_READY=1
one cpu1-a CPUS=1 $cut BOOT_ARGS=serial=0 UVM_VMM_READY=1; one cpu1-b CPUS=1 $cut BOOT_ARGS=serial=0 UVM_VMM_READY=1
one cpu2-a CPUS=2 $cut "$args" UVM_VMM_READY=1; one cpu2-b CPUS=2 $cut "$args" UVM_VMM_READY=1
ls -lsk base/ready-*.mem 2> /dev/null | awk '{print "FILE", $NF, $6 / 1024 " MB long,", $1 / 1024 " MB on disk"}'
python3 - <<'P'
rows = [l.split() for l in open("log/rows.txt")]
v = {r[1]: float(r[4]) for r in rows if r and r[0] == "ROW" and r[4] != "-"}
for name in ("base", "cut", "ready"):
    x = sorted(t for k, t in v.items() if k.startswith(name + "-"))
    print("%s: %s" % (name, " ".join("%.2f" % t for t in x)))
print("in order:", " ".join("%s %.2f" % kv for kv in v.items()))
ids = [r for r in rows if r and r[0] == "ID"]
print("boot sessions all different:", len({r[2] for r in ids}) == len(ids), "of", len(ids))
P
