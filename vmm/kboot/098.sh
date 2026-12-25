# UVM_VMM_READY=1 as the default: the kernel as prepared by the first start, kept beside the collection. Against UVM_VMM_READY= in turns,
# then 2 GB, 8 GB, one and two processors (each a first start that writes its own file and a second that uses it). Each start shows
# the machine ID and boot session the guest sees, which must differ between starts from the same file; the files and their sizes at the end.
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
  [ -s "vm-$k/ready.json" ] && guest "$k" 'sysctl -n kern.bootsessionuuid; ioreg -rd1 -c IOPlatformExpertDevice | grep IOPlatformUUID; sysctl -n hw.ncpu hw.memsize; date -u' 2>&1 | tr '\n' ' ' | sed "s/^/ID $k /" | tee -a log/rows.txt; echo
  down "$k"
}
one first UVM_VMM_READY=1
one ready-1 UVM_VMM_READY=1; one off-1 UVM_VMM_READY=; one off-2 UVM_VMM_READY=; one ready-2 UVM_VMM_READY=1
one ready-3 UVM_VMM_READY=1; one off-3 UVM_VMM_READY=
one 2g-a MEM=2G; one 2g-b MEM=2G; one 8g-a MEM=8G; one 8g-b MEM=8G
one cpu1-a CPUS=1; one cpu1-b CPUS=1; one cpu2-a CPUS=2; one cpu2-b CPUS=2
ls -lsk base/ready-*.mem 2> /dev/null | awk '{print "FILE", $NF, $6 / 1024 " MB long,", $1 / 1024 " MB on disk"}'
python3 - <<'P'
rows = [l.split() for l in open("log/rows.txt")]
v = {r[1]: float(r[4]) for r in rows if r and r[0] == "ROW" and r[4] != "-"}
for name in ("ready", "off"):
    x = sorted(t for k, t in v.items() if k.startswith(name + "-"))
    print("%s: %s" % (name, " ".join("%.2f" % t for t in x)))
print("in order:", " ".join("%s %.2f" % kv for kv in v.items()))
ids = [r for r in rows if r and r[0] == "ID"]
print("boot sessions all different:", len({r[2] for r in ids}) == len(ids), "of", len(ids))
P
