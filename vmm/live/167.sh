# The library cache with hashes for its code only (CACHE_HASHES=code) against hashes for all of it, on the HFS+ base. Five starts each, in turns.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
[ -f log/warm.txt ] && cp log/warm.txt "$W/vmm/guest/build/warm"
both() { sudo python3 "$B/cachemap.py" mnt/System/Library/dyld/dyld_shared_cache_x86_64{,.01}; hfsimage hfsall; CACHE_HASHES=code hfsimage hfscode; }
mounted both; ls -ls hfsall/disk.img hfscode/disk.img; cat hfsall/disk.img hfscode/disk.img > /dev/null
for r in 1 2 3 4 5; do
  if ((r % 2)); then o="code all"; else o="all code"; fi
  for k in $o; do HFS=hfs$k; BOOT_ARGS="$KCARGS uvm.warm=0" one hfs-$k-$r; [ $r = 1 ] && guest hfs-$k-1 'codesign -dvv /bin/ls 2>&1 | head -4; perl -e "print 1+1, qq(\n)"; dmesg | grep -i "code sign\|cs_\|amfi" | tail -5'; down hfs-$k-$r; rm -f "vm-hfs-$k-$r/boot.kc"; done
done
python3 "$H/ci/pairs.py" log hfs-all hfs-code
