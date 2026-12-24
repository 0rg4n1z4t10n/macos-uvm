# Two ways to use less memory in a start, one by one and together: hashes for the code only in the library cache's signature (code), a list of what to read ahead with only the pages that a start used (used), both (both), against today's (all). Up to eight starts each in turns.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"; export WARM=$W/vmm/guest/warm/24H241.txt
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
[ -f hfsall/disk.img ] || mounted hfsimage hfsall
again() { # FOLDER HASHES: a copy of hfsall whose library cache is signed in another way
  local d; rm -rf "$1"; mkdir "$1" mntw 2> /dev/null; cp -c hfsall/* "$1/"
  d=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage "$1/disk.img" | awk '/HFS/ {print $1; exit}')
  sudo mount -t hfs -o nobrowse "$d" "$PWD/mntw" && sudo env CACHE_HASHES="$2" python3 "$W/vmm/recovery/resign.py" mntw/System/Library/dyld/dyld_shared_cache_x86_64 mntw/System/Library/dyld/dyld_shared_cache_x86_64.01 | grep now
  sudo umount "$PWD/mntw"; hdiutil detach "$d" > /dev/null
}
rm -rf base; mkdir base; cp -c hfsall/* base/; cp kit/boot.kc base/boot.kc; sed -n 's/.*"volume": "\([^"]*\)".*/media=\1/p' base/image.json | head -1 > base/boot-uuid
"$B/warmlist.sh" base used.txt || exit 1; cp used.txt log/used.txt
list() { # FOLDER: its list of what to read ahead is used.txt
  local d; d=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage "$1/disk.img" | awk '/HFS/ {print $1; exit}'); mkdir -p mntw
  sudo mount -t hfs -o nobrowse "$d" "$PWD/mntw" && sudo cp used.txt mntw/usr/local/uvm/warm && cmp used.txt mntw/usr/local/uvm/warm && echo "$1 has the shorter list"; sudo umount "$PWD/mntw"; hdiutil detach "$d" > /dev/null
}
again hfscode code; rm -rf hfsused hfsboth; mkdir hfsused hfsboth; cp -c hfsall/* hfsused/; cp -c hfscode/* hfsboth/; list hfsused; list hfsboth; cat hfs{all,code,used,both}/disk.img > /dev/null
k=(all code used both); n=4
for r in 151 152 153 154 155 156 157 158; do for ((i = 0; i < n; i++)); do
  v=${k[$(((i * (r % 2 ? 1 : n - 1) + r) % n))]}; HFS=hfs$v BOOT_ARGS="$KCARGS" one hfs-$v-$r > /dev/null; down hfs-$v-$r; rm -f "vm-hfs-$v-$r/boot.kc"
done; done
python3 "$H/ci/marks.py" <(grep -E -- "-15[1-8] " log/rows.txt) "${k[@]}"; python3 "$H/ci/hostspeed.py" <(grep -E -- "-15[1-8] " log/rows.txt) log "${k[@]}"
