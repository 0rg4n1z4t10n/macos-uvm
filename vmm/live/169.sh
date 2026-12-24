# On the HFS+ base with the disk's reads asked for first and helpers, five starts each, in turns: Apple's name lookups (apple), lookups that don't load libnetwork (quiet, hostfs.c changes one byte of the library cache), with that a kernel that maps a file while it's still being read (map), and with both the cache's signature handed to the kernel by the helpers (sign).
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
export WARM=$W/vmm/guest/warm/24H241.txt; plutil -extract ProductBuildVersion raw /System/Library/CoreServices/SystemVersion.plist
rm -rf hfs hfsall hfsnet; mounted hfsimage hfsall; LIBNETWORK=1 mounted hfsimage hfsnet; cat hfsall/disk.img hfsnet/disk.img > /dev/null
eval "$(sed -n '/^net() {/,/^}/p' "$W/vmm/live/167.sh")"
k=(apple quiet map sign)
for r in 41 42 43 44 45; do
  for i in 0 1 2 3; do
    v=${k[$(((i * (r % 2 ? 1 : 3) + r) % 4))]}; HFS=hfsall a=""; unset UVM_VMM_SET
    case $v in apple) HFS=hfsnet ;; map | sign) export UVM_VMM_SET=vm_object_copy_delayed_paging_wait_disable=1 ;; esac
    [ $v != sign ] || a="uvm.warm=39"
    BOOT_ARGS="$KCARGS $a" one hfs-$v-$r; net hfs-$v-$r
    [ $r != 41 ] || { guest hfs-$v-$r 'ls /usr/bin/curl /usr/bin/nc /usr/bin/perl; /usr/bin/perl -e "print join(q(.), unpack(q(C4), scalar gethostbyname(q(github.com)))), qq(\n)"; /usr/bin/curl -sSI -m 20 https://github.com | head -3; /usr/local/uvm/lookup github.com dns.google no-such-name.invalid; echo nameserver 192.0.2.1 > /etc/resolv.conf; /usr/local/uvm/lookup example.com'; } > log/169-$v.txt 2>&1
    down hfs-$v-$r; rm -f "vm-hfs-$v-$r/boot.kc"
  done
done > log/169-boots.txt; grep -c ROW log/169-boots.txt; grep -m2 "copy_delayed" log/169-boots.txt
python3 "$H/ci/marks.py" log/rows.txt apple quiet map sign; grep "NET.*-4[0-9] " log/169-boots.txt; tail -n 60 log/169-apple.txt log/169-quiet.txt | cut -c1-160
