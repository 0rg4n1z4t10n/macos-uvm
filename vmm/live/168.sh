# Process 1 on the HFS+ base by its own marks: as before (old), three helpers reading ahead (warm), and services as copies as well (both), then warm with hashes for the cache's code only (code). Six starts each, in turns.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
cp log/warm.txt "$W/vmm/guest/build/warm"
both() { hfsimage hfsall; CACHE_HASHES=code hfsimage hfscode; }
rm -rf hfs; mounted both; df -h . | tail -1; cat hfsall/disk.img hfscode/disk.img > /dev/null
k=(old warm both code)
for r in 1 2 3 4 5 6; do
  for i in 0 1 2 3; do
    v=${k[$(((i * (r % 2 ? 1 : 3) + r) % 4))]}; HFS=hfsall a="uvm.fork=0"
    case $v in old) a="uvm.fork=0 uvm.warm=0" ;; both) a="" ;; code) HFS=hfscode ;; esac
    BOOT_ARGS="$KCARGS $a" one hfs-$v-$r; down hfs-$v-$r; rm -f "vm-hfs-$v-$r/boot.kc"
  done
done > log/168-boots.txt; grep -c ROW log/168-boots.txt
python3 "$H/ci/marks.py" log/rows.txt old warm both code; tail -24 log/rows.txt | cut -c1-330
