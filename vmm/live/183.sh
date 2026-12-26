# The byte that keeps libnetwork out of name lookups (quiet) against Apple's way (apple), with the new defaults: first command and web answer, six starts each in turns; what lookups answer on both sides: IPv4, IPv6 only, no such name, no server that answers. Then 300 short programs and a dozen different ones right after the first command, with the new signature and with hashes for the whole file (whole), four starts each.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"; export WARM=$W/vmm/guest/warm/24H241.txt
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
rm -rf hfs*; LIBNETWORK=1 mounted hfsimage hfsnet; mounted hfsimage hfsall; cat hfsnet/disk.img hfsall/disk.img > /dev/null
eval "$(sed -n '/^net() {/,/^}/p' "$W/vmm/live/167.sh"; sed -n '/^storm() {/,/^}/p' "$W/vmm/live/171.sh")"
turns() { # ROUNDS VARIANTS WHAT: starts in turns
  local r i v n k; k=($2); n=${#k[@]}
  for r in $1; do for ((i = 0; i < n; i++)); do
    v=${k[$(((i * (r % 2 ? 1 : n - 1) + r) % n))]}; HFS=hfsall; case $v in apple) HFS=hfsnet;; whole) HFS=hfswhole;; esac
    BOOT_ARGS="$KCARGS" one hfs-$v-$r | cut -c1-60; $3 hfs-$v-$r
    [ "$r" != 172 ] || guest hfs-$v-$r 'cat /usr/local/uvm/changed; L=/usr/local/uvm/lookup; $L github.com ipv6.google.com no-such-name.invalid 192.0.2.7 localhost; echo "== no server answers"; echo nameserver 192.0.2.1 > /etc/resolv.conf; $L example.com' > log/183-$v.txt 2>&1
    down hfs-$v-$r; rm -f "vm-hfs-$v-$r/boot.kc"
  done; done
}
turns "171 172 173 174 175 176" "apple quiet" net
python3 "$H/ci/marks.py" <(grep -E -- "-17[1-6] " log/rows.txt) apple quiet; python3 "$H/ci/hostspeed.py" <(grep -E -- "-17[1-6] " log/rows.txt) log apple quiet
sed 's/[0-9.]* ms/N ms/' log/183-apple.txt > a.txt; sed 's/[0-9.]* ms/N ms/' log/183-quiet.txt > q.txt; diff a.txt q.txt && echo same answers
rm -rf hfsnet; CACHE_HASHES=all mounted hfsimage hfswhole; cat hfswhole/disk.img > /dev/null; turns "181 182 183 184" "whole new" storm
