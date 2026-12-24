# On top of the new defaults (new: hashes for the code only, the shorter list): the disk's reads asked for by a process beside uvm-init (aside); the first command by bash itself, which Apple's sh only starts (bash); a shell that does nothing started beside uvm-init (shell); a web request as the first command (web). Up to eight starts each in turns. Then the limit for wired memory while the kernel still sets memory up.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 nbuf=2048"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"; export WARM=$W/vmm/guest/warm/24H241.txt
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
[ hfsall/image.json -nt "$W/vmm/guest/pid1.c" ] || { rm -rf hfs*; mounted hfsimage hfsall; }
cat hfsall/disk.img > /dev/null; eval "$(sed -n '/^net() {/,/^}/p' "$W/vmm/live/167.sh")"
k=(new aside bash shell web); n=5
for r in 161 162 163 164 165 166 167 168; do for ((i = 0; i < n; i++)); do
  v=${k[$(((i * (r % 2 ? 1 : n - 1) + r) % n))]}; HFS=hfsall a=""; export FIRST=/bin/sh WEB=""
  case $v in aside) a=uvm.warm=95;; bash) FIRST=/bin/bash;; shell) a=uvm.warm=1055;; web) WEB="/usr/local/uvm/lookup -t github.com";; esac
  HFS=$HFS BOOT_ARGS="$KCARGS $a" one hfs-$v-$r | cut -c1-60
  [ $v != web ] || grep -h web vm-hfs-$v-$r/ready.err vm-hfs-$v-$r/ready.json | tail -2
  [ $r$v != 161new ] || guest hfs-$v-$r 'sysctl hw.memsize; for i in 1 2 3 4 5 6 7 8 9 10; do echo $(sysctl -n vm.pages vm.global_user_wire_limit); sleep 0.7; done; for s in "/bin/sh" "exec -a /bin/sh /bin/bash"; do eval "$s -c \"echo \\\$0 \\\$BASH \\\$SHELLOPTS; env\"" | sort | cksum; done' 2>&1
  down hfs-$v-$r; rm -f "vm-hfs-$v-$r/boot.kc"
done; done
python3 "$H/ci/marks.py" <(grep -E -- "-16[1-8] " log/rows.txt) "${k[@]}"; python3 "$H/ci/hostspeed.py" <(grep -E -- "-16[1-8] " log/rows.txt) log "${k[@]}"
