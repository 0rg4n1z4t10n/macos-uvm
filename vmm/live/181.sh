# Reading ahead only what a start uses: a list made from the pages that were used (used) against today's, which also has what the kernel read around them (all), and no reading ahead (none). And what it costs that Apple's /bin/sh is a program that only starts bash: the first command by /bin/bash itself (bash). And the shorter list with the disk's reads asked for by a process beside uvm-init (aside). Six starts each, in turns.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh"; sed -n '/^refresh()/,/^}/p' "$W/vmm/live/171.sh"; sed -n '/^net() {/,/^}/p' "$W/vmm/live/167.sh")"
"$B/get-basesystem.sh"
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
export WARM=$W/vmm/guest/warm/24H241.txt
if [ -f hfsall/disk.img ]; then refresh hfsall; else mounted hfsimage hfsall; fi
rm -rf base; mkdir base; cp -c hfsall/* base/; cp kit/boot.kc base/boot.kc; sed -n 's/.*"volume": "\([^"]*\)".*/media=\1/p' base/image.json | head -1 > base/boot-uuid
"$B/warmlist.sh" base used.txt || exit 1; cp used.txt log/used.txt
for f in "$WARM" used.txt; do awk '/^!/ {exit} !/^[\/?]/ {s += $2; n++} END {print FILENAME, s / 1024, "MB in", n, "parts"}' "$f"; done
rm -rf hfsused; mkdir hfsused; cp -c hfsall/* hfsused/
d=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage hfsused/disk.img | awk '/HFS/ {print $1; exit}'); mkdir -p mntw
sudo mount -t hfs -o nobrowse "$d" "$PWD/mntw" && sudo cp used.txt mntw/usr/local/uvm/warm && cmp used.txt mntw/usr/local/uvm/warm && echo "list replaced"; sudo umount "$PWD/mntw"; hdiutil detach "$d" > /dev/null
cat hfsall/disk.img hfsused/disk.img > /dev/null
k=(all used none bash aside)
for r in 81 82 83 84 85 86; do
  for i in 0 1 2 3 4; do
    v=${k[$(((i * (r % 2 ? 1 : 4) + r) % 5))]}; HFS=hfsall a=""; case $v in used|aside) HFS=hfsused;; esac; [ $v != aside ] || a=uvm.warm=95; [ $v != none ] || a=uvm.warm=0; FIRST=/bin/sh; [ $v != bash ] || FIRST=/bin/bash; export FIRST
    BOOT_ARGS="$KCARGS $a" one hfs-$v-$r; net hfs-$v-$r
    [ "$r$v" != 81all ] || guest hfs-$v-$r 'sysctl hw.memsize; for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16; do echo $(sysctl -n kern.monotonicclock vm.pages vm.global_user_wire_limit 2>&1); sleep 0.5; done' > log/181-limit.txt 2>&1
    down hfs-$v-$r; rm -f "vm-hfs-$v-$r/boot.kc"
  done
done > log/181-boots.txt; grep -c ROW log/181-boots.txt
python3 "$H/ci/marks.py" <(grep -- "-8[0-9] " log/rows.txt) all used none bash aside; python3 "$H/ci/hostspeed.py" <(grep -- "-8[0-9] " log/rows.txt) log all used none bash aside; grep "NET.*-8[0-9] " log/181-boots.txt; cat log/181-limit.txt
HFS=hfsall BOOT_ARGS="$KCARGS" one hfs-sh-87; for s in "" "exec -a /bin/sh /bin/bash"; do guest hfs-sh-87 "${s:-/bin/sh} -c 'echo \$0 \$BASH \$SHELLOPTS \$BASHOPTS; env | sort'"; done; down hfs-sh-87
