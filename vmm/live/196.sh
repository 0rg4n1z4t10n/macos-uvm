# On top of the new defaults: the library cache's signature in two parts, the second after the first command and nothing held (later). Eight starts each in turns.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 nbuf=2048"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"; export WARM=$W/vmm/guest/warm/24H241.txt
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
[ hfsall/image.json -nt "$W/vmm/guest/pid1.c" ] || { rm -rf hfs*; mounted hfsimage hfsall; }
[ hfslater/image.json -nt "$W/vmm/guest/pid1.c" ] || CACHE_HASHES=later mounted hfsimage hfslater; cat hfs{all,later}/disk.img > /dev/null; eval "$(sed -n '/^net() {/,/^}/p' "$W/vmm/live/167.sh")"
k=(new later); n=2
for r in 191 192 193 194 195 196 197 198; do for ((i = 0; i < n; i++)); do
  v=${k[$(((i * (r % 2 ? 1 : n - 1) + r) % n))]}; HFS=hfsall a=""; export FIRST=/bin/sh
  case $v in later) HFS=hfslater a="cs_enforcement_disable=1 uvm.warm=287 uvm.hold=0";; aside) a=uvm.warm=95;; bash) FIRST=/bin/bash;; shell) a=uvm.warm=1055;; esac
  HFS=$HFS BOOT_ARGS="$KCARGS $a" one hfs-$v-$r | cut -c1-60
  down hfs-$v-$r; rm -f "vm-hfs-$v-$r/boot.kc"
done; done
python3 "$H/ci/marks.py" <(grep -E -- "-19[1-8] " log/rows.txt) "${k[@]}"; python3 "$H/ci/hostspeed.py" <(grep -E -- "-19[1-8] " log/rows.txt) log "${k[@]}"
