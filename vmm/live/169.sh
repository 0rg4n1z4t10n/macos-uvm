# Name lookups that don't load libnetwork (quiet, hostfs.c changes one byte of the library cache) against Apple's way (apple), on the HFS+ base with the disk's reads asked for first and helpers. Six starts each, in turns.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
export WARM=$W/vmm/guest/warm/24H241.txt; plutil -extract ProductBuildVersion raw /System/Library/CoreServices/SystemVersion.plist
rm -rf hfs hfsall hfsnet; mounted hfsimage hfsall; LIBNETWORK=1 mounted hfsimage hfsnet; cat hfsall/disk.img hfsnet/disk.img > /dev/null
eval "$(sed -n '/^net() {/,/^}/p' "$W/vmm/live/167.sh")"
k=(apple quiet)
for r in 41 42 43 44 45 46; do
  for i in 0 1; do
    v=${k[$(((i + r) % 2))]}; HFS=hfsall; [ $v = quiet ] || HFS=hfsnet
    BOOT_ARGS="$KCARGS" one hfs-$v-$r; net hfs-$v-$r
    [ $r != 41 ] || { guest hfs-$v-$r 'ls /usr/bin/curl /usr/bin/nc /usr/bin/perl; /usr/bin/perl -e "print join(q(.), unpack(q(C4), scalar gethostbyname(q(github.com)))), qq(\n)"; /usr/bin/curl -sSI -m 20 https://github.com | head -3'; } > log/169-$v.txt 2>&1
    down hfs-$v-$r; rm -f "vm-hfs-$v-$r/boot.kc"
  done
done > log/169-boots.txt; grep -c ROW log/169-boots.txt
python3 "$H/ci/marks.py" log/rows.txt apple quiet; grep "NET.*-4[0-9] " log/169-boots.txt; tail -n 9 log/169-*t.txt log/169-apple.txt | cut -c1-160
