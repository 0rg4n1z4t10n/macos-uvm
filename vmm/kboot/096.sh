# Why a Mac slowed from start to start in 094 (process 1 at 1.6 s first, 2.4 to 3.3 later): before each start what is left of
# earlier VMs, the host's memory (vm_stat), its three busiest processes and hostspeed. The starts take turns between nbuf=2048 and
# the kernel's own number of disk buffers, and UVM_VMM_CFG_MEM on and off, through plain uvm-start.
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
  local k=$1
  echo "LEFT $k $(pgrep -lf 'uvm-vmm-core|uvm-start|uvmctl' | tr '\n' ';')" | tee -a log/rows.txt
  vm_stat | awk -v k="$k" '/page size/ {p = $8} /Pages free/ {f = $3} /Pages occupied by compressor/ {c = $5} /Pageouts/ {o = $2} /Swapouts/ {s = $2}
    /File-backed pages/ {fb = $3} END {printf "MEM %s free %d MB compressed %d MB file-backed %d MB pageouts %s swapouts %s\n", k, f * p / 2^20, c * p / 2^20, fb * p / 2^20, o, s}' | tee -a log/rows.txt
  echo "TOP $k $(top -l 2 -s 1 -o cpu -n 3 -stats pid,command,cpu | tail -3 | tr -s ' ' | tr '\n' ';')" | tee -a log/rows.txt
  echo "HOST $k $(./hostspeed) load $(sysctl -n vm.loadavg)" | tee -a log/rows.txt
  pmset -g therm 2> /dev/null | grep -i "limit" | tr '\n' ' '; echo
}
one() {
  local k=$1 cfg=$2 args="serial=0 delay_above_gb=1 nbuf=2048"
  case $k in nonbuf-*) args="serial=0 delay_above_gb=1" ;; esac
  guard
  host "$k"
  UVM_VMM_CFG_MEM=$cfg BOOT_ARGS=$args boot "$k" "$B/uvm-start" base/disk.img "vm-$k"
  echo "CFG $k $cfg" >> log/rows.txt
  down "$k"
}
one nbuf-1 0; one nonbuf-1 1; one nbuf-2 1; one nonbuf-2 0; one nonbuf-3 0; one nbuf-3 1; one nonbuf-4 1; one nbuf-4 0
host end
python3 - <<'P'
rows = [l.split() for l in open("log/rows.txt")]
cfg = {r[1]: r[2] for r in rows if r and r[0] == "CFG"}
v = {r[1]: float(r[4]) for r in rows if r and r[0] == "ROW" and r[4] != "-"}
for name, pick in (("nbuf", lambda k: k.startswith("nbuf-")), ("no nbuf", lambda k: k.startswith("nonbuf-")),
                   ("CFG_MEM on", lambda k: cfg.get(k) == "1"), ("CFG_MEM off", lambda k: cfg.get(k) == "0")):
    x = sorted(t for k, t in v.items() if pick(k))
    print("%s: %s, median %s" % (name, " ".join("%.2f" % t for t in x), "%.2f" % ((x[len(x) // 2 - 1] + x[len(x) // 2]) / 2) if x else "-"))
print("in order:", " ".join("%s %.2f" % kv for kv in v.items()))
P
