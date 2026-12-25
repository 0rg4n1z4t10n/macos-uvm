# The defaults once more, with the agent starting bash itself for /bin/sh: the first command (new) and a web request as the first command (web), six starts each in turns. Does a shell see the same as through Apple's sh?
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 nbuf=2048"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"; export WARM=$W/vmm/guest/warm/24H241.txt
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
[ hfsall/image.json -nt "$W/vmm/guest/pid1.c" ] || { rm -rf hfs*; mounted hfsimage hfsall; }
cat hfsall/disk.img > /dev/null; eval "$(sed -n '/^net() {/,/^}/p' "$W/vmm/live/167.sh")"
k=(new web); n=2
for r in 201 202 203 204 205 206; do for ((i = 0; i < n; i++)); do
  v=${k[$(((i * (r % 2 ? 1 : n - 1) + r) % n))]}; HFS=hfsall a=""; export FIRST=/bin/sh WEB=""
  case $v in web) WEB="/usr/local/uvm/lookup -t github.com";; esac
  HFS=$HFS BOOT_ARGS="$KCARGS $a" one hfs-$v-$r | cut -c1-60
  [ $r$v != 201new ] || { for s in "" /usr/bin/env; do sudo python3 "$B/uvmctl.py" --vsock vm-hfs-$v-$r exec -- $s /bin/sh -c 'echo "$0 $BASH $SHELLOPTS $BASH_VERSION"; env; ulimit -a; umask' | sort > "sh$(basename "$s").txt"; done; diff sh.txt shenv.txt && echo "the same shell, $(wc -l < sh.txt) lines"; }
  down hfs-$v-$r; rm -f "vm-hfs-$v-$r/boot.kc"
done; done
python3 "$H/ci/marks.py" <(grep -E -- "-20[1-6] " log/rows.txt) "${k[@]}"; python3 "$H/ci/hostspeed.py" <(grep -E -- "-20[1-6] " log/rows.txt) log "${k[@]}"
