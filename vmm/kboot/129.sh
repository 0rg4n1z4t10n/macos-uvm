# 127 again without its plain starts (they passed: 2.26 to 3.33 s, the commpage line in each), its layer made otherwise: hdiutil create
# ended that session at once. On macOS 15: (2) the PAUSE
# that waits (f634ebb4): a layer disk is written and partly deleted in the guest, remounted read-only, then the VMM gets SIGUSR1;
# a clone made at once (as the uvm tool did) and one made after UVM_VMM_PAUSED appears are checked with fsck_hfs; (3) the commpage's first
# write (Linux kernel thread's 01c587c2): plain starts say so, held 30 ms at the worst moment it still starts, TEST=0 gives the window's
# length, and without the change but held (last, on purpose) it panics.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; git -C "$W" log --oneline -1 | cut -c1-80; build || exit 1
cc -O2 -Wall -Wextra -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c" || exit 1
guard
"$B/get-basesystem.sh"
export LIMIT=70
"$B/mkbase.sh" base > mkbase.log 2>&1; grep -a "made in" mkbase.log | cut -c1-80; [ -f base/disk.img ] || { tail -20 mkbase.log; exit 1; }
fsck_copy() {
  local dev; dev=$(hdiutil attach -nomount -readonly -imagekey diskimage-class=CRawDiskImage "$1" | awk 'NR==1 {print $1}')
  [ -n "$dev" ] || { echo "$1: no attach"; return; }
  echo "$2: $(fsck_hfs -fn "${dev/disk/rdisk}" 2>&1 | tail -2 | tr '\n' ' ')"
  hdiutil detach -quiet "$dev"
}
for r in 1 2 3; do
  guard
  rm -f layer.img; dd if=/dev/zero of=layer.img bs=1m count=512 2> /dev/null
  dev=$(hdiutil attach -nomount -imagekey diskimage-class=CRawDiskImage layer.img | awk 'NR==1 {print $1}')
  [ -n "$dev" ] && newfs_hfs -J -v L "$dev" > /dev/null && hdiutil detach -quiet "$dev" || { echo "no layer disk ($dev)"; exit 1; }
  export DISKS=$PWD/layer.img UVM_VMM_PAUSED=$PWD/vm-p$r/paused
  boot "p$r" "$B/uvm-start" base/disk.img "vm-p$r"
  guest "p$r" 'd=$(ls /dev/disk[0-9] | tail -1); mkdir -p /private/tmp/l && mount -t hfs $d /private/tmp/l || { ls -l /dev/disk*; mount; exit 1; }
    for i in $(seq 40); do dd if=/dev/urandom of=/private/tmp/l/f$i bs=1m count=4 2>/dev/null; done
    for i in $(seq 1 2 40); do rm /private/tmp/l/f$i; done
    mount -u -r /private/tmp/l && echo "layer $d written, read-only: $(ls /private/tmp/l | wc -l) files"' 2>&1 | sed "s/^/GUEST p$r /"
  pid=$(cat "vm-p$r/uvm-vmm.pid"); t0=$(now)
  kill -USR1 "$pid"; cp -c layer.img early.img
  for _ in $(seq 800); do [ -e "vm-p$r/paused" ] && break; sleep 0.01; done
  echo "p$r: paused file after $(python3 -c "import time; print('%.3f' % (time.time() - $t0))") s: $([ -e "vm-p$r/paused" ] && echo yes || echo NO)"
  cp -c layer.img late.img
  grep -a "uvm-vmm: paused\|waiting for signal" "vm-p$r/vmm.err" | head -3 | sed "s/^/p$r /"
  kill -USR2 "$pid"; sleep 1
  guest "p$r" 'echo alive after resume' 2>&1 | sed "s/^/GUEST p$r /"
  down "p$r"; unset DISKS UVM_VMM_PAUSED
  fsck_copy early.img "p$r at once"; fsck_copy late.img "p$r after the file"; fsck_copy layer.img "p$r after stop"
  rm -f early.img late.img
done
for tag in t30 t0 off30; do
  guard
  case $tag in
    t30) export UVM_VMM_COMMPAGE_TEST=30;;
    t0) export UVM_VMM_COMMPAGE_TEST=0;;
    off30) export UVM_VMM_COMMPAGE=0 UVM_VMM_COMMPAGE_TEST=30 LIMIT=30;;
  esac
  boot "$tag" "$B/uvm-start" base/disk.img "vm-$tag"
  grep -a "commpage" "vm-$tag/vmm.err" | sed "s/^/$tag /"
  grep -aE "panic|commpage|Backtrace|0x[0-9a-f]{16} : 0x" "vm-$tag/serial.log" | head -12 | cut -c1-200 | sed "s/^/SERIAL $tag /"
  down "$tag"; unset UVM_VMM_COMMPAGE UVM_VMM_COMMPAGE_TEST
done
stop
