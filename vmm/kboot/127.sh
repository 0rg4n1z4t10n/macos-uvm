# On macOS 15: (1) today's starts with versions patch 0011 (virtio register offset) against session 106's 2.07 s; (2) the PAUSE
# that waits (f634ebb4): a layer disk is written and partly deleted in the guest, remounted read-only, then the VMM gets SIGUSR1;
# a clone made at once (as the uvm tool did) and one made after UVM_VMM_PAUSED appears are checked with fsck_hfs.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; build || exit 1
cc -O2 -Wall -Wextra -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c" || exit 1
guard
"$B/get-basesystem.sh"
export LIMIT=70
"$B/mkbase.sh" base > mkbase.log 2>&1; grep -a "made in" mkbase.log | cut -c1-80; [ -f base/disk.img ] || { tail -20 mkbase.log; exit 1; }
for r in 1 2 3; do guard; boot "d$r" "$B/uvm-start" base/disk.img "vm-d$r"; down "d$r"; done
fsck_copy() {
  local dev; dev=$(hdiutil attach -nomount -readonly -imagekey diskimage-class=CRawDiskImage "$1" | awk 'NR==1 {print $1}')
  [ -n "$dev" ] || { echo "$1: no attach"; return; }
  echo "$2: $(fsck_hfs -fn "${dev/disk/rdisk}" 2>&1 | tail -2 | tr '\n' ' ')"
  hdiutil detach -quiet "$dev"
}
for r in 1 2 3; do
  guard
  rm -f layer.cdr; hdiutil create -quiet -layout NONE -fs JHFS+ -volname L -size 512m -format UDTO layer >/dev/null && mv layer.cdr layer.img || exit 1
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
stop
