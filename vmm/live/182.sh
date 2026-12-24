# The library cache's signature, which costs first uses of memory: today's (all), hashes for the code only (code), in two parts with commands held until the second is there (held), held with two helpers reading ahead in place of three, so that four processes share the four processors (less), and the second part only after the first command with nothing held (later). Six starts each in turns; the images for the code only are copies of one, signed again.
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
for i in "hfscode code"; do again $i; done 2>&1 | tee signing.txt; [ "$(grep -c now signing.txt)" = 2 ] || exit 1; rm -rf hfslater; CACHE_HASHES=later mounted hfsimage hfslater; cat hfs{all,code,later}/disk.img > /dev/null
k=(all code held less later); n=5
for r in 141 142 143 144 145 146; do for ((i = 0; i < n; i++)); do
  v=${k[$(((i * (r % 2 ? 1 : n - 1) + r) % n))]}; HFS=hfsall a=""
  case $v in code) HFS=hfscode;; held) HFS=hfslater a=cs_enforcement_disable=1;; later) HFS=hfslater a="cs_enforcement_disable=1 uvm.warm=287 uvm.hold=0";; less) HFS=hfslater a="cs_enforcement_disable=1 uvm.warm=543";; esac
  HFS=$HFS BOOT_ARGS="$KCARGS $a" one hfs-$v-$r > /dev/null
  case $v in held|less|later) echo "SIGNED hfs-$v-$r $(guest hfs-$v-$r 'cat /var/run/uvm-signed' 2>&1)";; esac
  down hfs-$v-$r; rm -f "vm-hfs-$v-$r/boot.kc"
done; done
python3 "$H/ci/marks.py" <(grep -E -- "-14[1-6] " log/rows.txt) "${k[@]}"; python3 "$H/ci/hostspeed.py" <(grep -E -- "-14[1-6] " log/rows.txt) log "${k[@]}"
