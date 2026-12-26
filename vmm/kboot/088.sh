# 085 again (it stopped in its build after 6 s, saying nothing; the build now shows make's log), with 086's look at the end.
# 1) The disk fix again: 084's first start went through direct-boot.sh, which didn't know DISKS' ":ro" (fixed): the base and
#    eight more disks, counted in the guest. 2) Exits the VMM causes itself: -P (an exit at each PAUSE, which the VMM only
#    counts, 7,000 per boot in 084) is now off by default; three starts each with and without it, in turns, with every
#    processor's exits by reason at the first command.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; command -v make cc clang | tr '\n' ' '; echo; build || exit 1
cc -O2 -Wall -Wextra -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c" || exit 1
guard
"$B/get-basesystem.sh"
"$B/mkbase.sh" base > mkbase.log 2>&1; grep -a "made in" mkbase.log | cut -c1-80
export NETKEY=$KEY NET=1
for i in 1 2 3 4 5 6 7 8; do mkfile -n 64m "extra$i.img"; done
DISKS="extra1.img extra2.img:ro extra3.img extra4.img extra5.img extra6.img extra7.img extra8.img" boot disks "$B/uvm-start" base/disk.img vm-disks
guest disks "ls /dev | grep -c '^disk[0-9]*\$'; ioreg -r -c AppleVirtIOBlockStorageDevice | grep -c 'AppleVirtIOBlockStorageDevice.*, registered'; ioreg -r -c AppleVirtIOBlockStorageDevice | grep -c '!registered'" 2> /dev/null |
  tr '\n' ' ' | sed 's/^/DISKS whole disks, registered, unregistered (want 9 9 0): /' | tee -a log/rows.txt; echo
grep -a "backing\|Invalid" vm-disks/vmm.err | head -3
down disks
one() {
  local k=$1
  guard
  case $k in
    pause-*) PAUSE_EXIT=1 boot "$k" "$B/uvm-start" base/disk.img "vm-$k" ;;
    nopause-*) boot "$k" "$B/uvm-start" base/disk.img "vm-$k" ;;
  esac
  if [ -s "vm-$k/ready.json" ]; then
    sudo pkill -INFO -x uvm-vmm-core; sleep 1
    grep -a "^uvm-vmm: vcpu" "vm-$k/vmm.err" > "log/exits-$k.txt"
    awk -v k="$k" '/exits=/ {n += substr($3, 7); for (i = 1; i <= NF; i++) if ($i ~ /^r40=/) p += substr($i, 5)} END {print "EXITS " k " all " n " pause " p}' "log/exits-$k.txt" | tee -a log/rows.txt
  fi
  down "$k"
}
one nopause-1; one pause-1; one pause-2; one nopause-2; one nopause-3; one pause-3
python3 - <<'P'
rows = [l.split() for l in open("log/rows.txt")]
for k in ("nopause", "pause"):
    v = [float(r[3]) for r in rows if r and r[0] == "ROW" and r[1].startswith(k + "-") and r[3] != "-"]
    e = [int(r[3]) for r in rows if r and r[0] == "EXITS" and r[1].startswith(k + "-")]
    print("%s: first command %s, average %.2f s over %d; exits at it %s" % (k, " ".join("%.2f" % x for x in v), sum(v) / len(v) if v else 0, len(v), e))
P
guard
UVM_VMM_CAPS=1 boot detail "$B/uvm-start" base/disk.img vm-detail
if [ -s vm-detail/ready.json ]; then
  sudo pkill -INFO -x uvm-vmm-core; sleep 1
  grep -a "^uvm-vmm: vmx\|^uvm-vmm: vcpu" vm-detail/vmm.err | tee log/exits-detail.txt | grep -a "vmx\|exits=\|local apic\|cmos" | cut -c1-600
fi
down detail
