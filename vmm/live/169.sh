# Process 1 on the HFS+ base by its own marks: as before (old), with helpers reading ahead and services as copies (both). Twelve starts each, in turns.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
cp log/warm.txt "$W/vmm/guest/build/warm"
rm -rf hfs; mounted hfsimage hfsall; cat hfsall/disk.img > /dev/null
k=(old both)
for r in 21 22 23 24 25 26 27 28 29 30 31 32; do
  for i in 0 1; do
    v=${k[$(((i + r) % 2))]}; HFS=hfsall a=""
    case $v in old) a="uvm.fork=0 uvm.warm=0" ;; esac
    BOOT_ARGS="$KCARGS $a" one hfs-$v-$r; down hfs-$v-$r; rm -f "vm-hfs-$v-$r/boot.kc"
  done
done > log/169-boots.txt; grep -c ROW log/169-boots.txt
python3 "$H/ci/marks.py" log/rows.txt old both; tail -24 log/rows.txt | cut -c1-330
