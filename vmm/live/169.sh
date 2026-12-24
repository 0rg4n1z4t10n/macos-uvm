# Process 1 on the HFS+ base by its own marks: as before (old), and with services as copies and helpers reading ahead (both), the disk's reads asked for by process 1 alone (adv), that and helpers (mix), helpers that look up names as well (names), and those that go on with the libraries of the first name lookup (more). Five starts each, in turns.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
export WARM=$W/vmm/guest/warm/24H241.txt; plutil -extract ProductBuildVersion raw /System/Library/CoreServices/SystemVersion.plist
rm -rf hfs hfsall; mounted hfsimage hfsall; cat hfsall/disk.img > /dev/null
eval "$(sed -n '/^net() {/,/^}/p' "$W/vmm/live/167.sh")"
k=(old both adv mix names more)
for r in 21 22 23 24 25; do
  for i in 0 1 2 3 4 5; do
    v=${k[$(((i * (r % 2 ? 1 : 5) + r) % 6))]}; HFS=hfsall a=""
    case $v in old) a="uvm.fork=0 uvm.warm=0" ;; adv) a="uvm.warm=2" ;; mix) a="uvm.warm=3" ;; names) a="uvm.warm=5" ;; more) a="uvm.warm=13" ;; esac
    BOOT_ARGS="$KCARGS $a" one hfs-$v-$r; net hfs-$v-$r; down hfs-$v-$r; rm -f "vm-hfs-$v-$r/boot.kc"
  done
done > log/169-boots.txt; grep -c ROW log/169-boots.txt
python3 "$H/ci/marks.py" log/rows.txt old both adv mix names more; grep "NET.*-2[0-9] " log/169-boots.txt
