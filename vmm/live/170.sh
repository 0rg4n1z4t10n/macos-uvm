# Network, name service and disks 150 ms after the agent (later) against all at once (more), then later without the libraries of the first lookup (none). Six starts each, in turns.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
export WARM=$W/vmm/guest/warm/24H241.txt; plutil -extract ProductBuildVersion raw /System/Library/CoreServices/SystemVersion.plist
rm -rf hfs hfsall; mounted hfsimage hfsall; cat hfsall/disk.img > /dev/null
eval "$(sed -n '/^net() {/,/^}/p' "$W/vmm/live/167.sh")"
k=(more later none)
for r in 31 32 33 34 35 36; do
  for i in 0 1 2; do
    v=${k[$(((i * (r % 2 ? 1 : 2) + r) % 3))]}; HFS=hfsall a=""
    case $v in more) a="uvm.warm=13" ;; later) a="uvm.warm=13 uvm.later=150" ;; none) a="uvm.warm=5 uvm.later=150" ;; esac
    BOOT_ARGS="$KCARGS $a" one hfs-$v-$r; net hfs-$v-$r; down hfs-$v-$r; rm -f "vm-hfs-$v-$r/boot.kc"
  done
done > log/170-boots.txt; grep -c ROW log/170-boots.txt
python3 "$H/ci/marks.py" log/rows.txt more later none; grep "NET.*-3[0-9] " log/170-boots.txt
