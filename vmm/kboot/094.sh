# The default with nbuf=2048 through plain uvm-start, and layers: 092 had four of five layer starts wait 13 s, all after the first one had
# used the same file read-write and was powered off. Now the layer read-only (and the guest mounts it so), and a fresh read-write copy;
# hostspeed before each, UVM_VMM_CFG_MEM=1 on every other start.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; build || exit 1
cc -O2 -Wall -Wextra -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c" || exit 1
cc -O2 -o hostspeed "$W/vmm/tools/hostspeed.c" || exit 1
guard
"$B/get-basesystem.sh"
"$B/mkbase.sh" base > mkbase.log 2>&1; grep -a "made in" mkbase.log | cut -c1-80
export NETKEY=$KEY NET=1
VMM_CORE=/usr/bin/true FOREGROUND=1 "$B/direct-boot.sh" base/disk.img vm-prep > /dev/null 2>&1
hdiutil create -quiet -size 64m -fs HFS+ -volname layer1 -layout GPTSPUD layer1.dmg
d=$(hdiutil attach -nobrowse layer1.dmg | awk '/layer1/ {print $1}'); mkdir /Volumes/layer1/bin
printf '#!/bin/sh\necho tool of layer 1\n' > /Volumes/layer1/bin/uvmtool1; chmod 755 /Volumes/layer1/bin/uvmtool1
echo '{"path": ["bin"]}' > /Volumes/layer1/uvm-layer.json; hdiutil detach -quiet "$d"; cp layer1.dmg layer1-clean.dmg
one() {
  local k=$1 cfg=$2
  guard
  echo "HOST $k $(./hostspeed)" | tee -a log/rows.txt
  case $k in
    ro-*) UVM_VMM_CFG_MEM=$cfg DISKS=layer1.dmg:ro BOOT_ARGS="serial=0 delay_above_gb=1 nbuf=2048 uvm.layers=1" boot "$k" "$B/uvm-start" base/disk.img "vm-$k" ;;
    rw-*) cp layer1-clean.dmg layer1-rw.dmg; UVM_VMM_CFG_MEM=$cfg DISKS=layer1-rw.dmg BOOT_ARGS="serial=0 delay_above_gb=1 nbuf=2048 uvm.layers=1" boot "$k" "$B/uvm-start" base/disk.img "vm-$k" ;;
    plain-*) UVM_VMM_CFG_MEM=$cfg boot "$k" "$B/uvm-start" base/disk.img "vm-$k" ;;
  esac
  echo "CFG $k $cfg" >> log/rows.txt
  grep -a "kcboot:" "vm-$k/vmm.err" | head -8
  [ -s "vm-$k/ready.json" ] && case $k in ro-*|rw-*) guest "$k" 'uvmtool1; cat /var/run/uvm-disks.txt; mount | grep layer' ;; esac
  grep -a "disks:" "log/serial-$k.log" 2> /dev/null | head -5
  down "$k"
}
one plain-1 0; one ro-1 1; one plain-2 1; one ro-2 0; one rw-1 0; one plain-3 0; one ro-3 1; one plain-4 1; one ro-4 0; one rw-2 1; one plain-5 0; one ro-5 1
python3 - <<'P'
rows = [l.split() for l in open("log/rows.txt")]
cfg = {r[1]: r[2] for r in rows if r and r[0] == "CFG"}
for k in ("plain", "ro", "rw"):
    for c in ("0", "1", None):
        for col, name in ((3, "from the command"), (4, "from the VMM")):
            v = sorted(float(r[col]) for r in rows if r and r[0] == "ROW" and r[1].startswith(k + "-") and r[col] != "-" and (c is None or cfg.get(r[1]) == c))
            print("%s cfg=%s %s: %s, median %s over %d" % (k, c or "any", name, " ".join("%.2f" % x for x in v), "%.2f" % v[len(v) // 2] if v else "-", len(v)))
P
