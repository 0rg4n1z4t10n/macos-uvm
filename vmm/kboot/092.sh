# The kernel thread's product setup as the default of uvm-start, on a base made again with the control channel thread's c4df134 (library cache hashed for its code only, shorter read-ahead list): five plain starts and five with one layer, no switches but the layer's,
# taking turns; hostspeed before each, UVM_VMM_CFG_MEM=1 on every other start.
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
echo '{"path": ["bin"]}' > /Volumes/layer1/uvm-layer.json; hdiutil detach -quiet "$d"
one() {
  local k=$1 cfg=$2
  guard
  echo "HOST $k $(./hostspeed)" | tee -a log/rows.txt
  case $k in
    layer-*) UVM_VMM_CFG_MEM=$cfg DISKS=layer1.dmg BOOT_ARGS="serial=0 delay_above_gb=1 uvm.layers=1" boot "$k" "$B/uvm-start" base/disk.img "vm-$k" ;;
    plain-*) UVM_VMM_CFG_MEM=$cfg boot "$k" "$B/uvm-start" base/disk.img "vm-$k" ;;
  esac
  echo "CFG $k $cfg" >> log/rows.txt
  grep -a "kcboot:" "vm-$k/vmm.err" | head -8
  [ -s "vm-$k/ready.json" ] && case $k in layer-*) guest "$k" 'uvmtool1; cat /var/run/uvm-disks.txt' ;; esac
  down "$k"
}
one plain-1 0; one layer-1 1; one plain-2 1; one layer-2 0; one plain-3 0; one layer-3 1; one plain-4 1; one layer-4 0; one plain-5 0; one layer-5 1
python3 - <<'P'
rows = [l.split() for l in open("log/rows.txt")]
cfg = {r[1]: r[2] for r in rows if r and r[0] == "CFG"}
for k in ("plain", "layer"):
    for c in ("0", "1", None):
        for col, name in ((3, "from the command"), (4, "from the VMM")):
            v = sorted(float(r[col]) for r in rows if r and r[0] == "ROW" and r[1].startswith(k + "-") and r[col] != "-" and (c is None or cfg.get(r[1]) == c))
            print("%s cfg=%s %s: %s, median %s over %d" % (k, c or "any", name, " ".join("%.2f" % x for x in v), "%.2f" % v[len(v) // 2] if v else "-", len(v)))
P
