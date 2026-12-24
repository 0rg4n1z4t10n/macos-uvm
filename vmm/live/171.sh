# What the first requests to the agent take one by one, and kernel traces of a start with today's settings, with the disk's reads asked for by a process of its own (now) and the signatures by helpers (sign). Then the byte that keeps libnetwork out of name lookups, once more with the images made the other way round (apple first), with that also the disk's reads asked for by a process of its own beside uvm-init (aside), five starts each, in turns; then what lookups answer on both sides: IPv4, IPv6 only, both, no such name, no server that answers.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
export WARM=$W/vmm/guest/warm/24H241.txt
refresh() { # today's programs in an image that a script before this one made
  local d; d=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage "$1/disk.img" | awk '/HFS/ {print $1; exit}'); mkdir -p mntw
  sudo mount -t hfs -o nobrowse "$d" "$PWD/mntw" && sudo cp "$W/vmm/guest/build/uvm-pid1" mntw/sbin/launchd && sudo cp "$W/vmm/guest/build/uvm-init" "$W/vmm/guest/build/uvm-net" mntw/usr/local/uvm/ &&
    cmp "$W/vmm/guest/build/uvm-pid1" mntw/sbin/launchd && echo "$1 has today's programs"
  sudo umount "$PWD/mntw"; hdiutil detach "$d" > /dev/null
}
if [ -f hfsall/disk.img ]; then refresh hfsall; else mounted hfsimage hfsall; fi; cat hfsall/disk.img > /dev/null
probe() { # what single requests take right after the agent is ready
  local t=hfs-$1 p; mkdir -p "vm-$t/vsock"; cp kit/boot.kc "vm-$t/"; sed -n 's/.*"volume": "\([^"]*\)".*/media=\1/p' hfsall/image.json | head -1 > "vm-$t/boot-uuid"
  sudo python3 "$B/firststeps.py" "vm-$t" 60 > "log/first-$1.txt" 2>&1 & p=$!; until [ -S "vm-$t/vsock/00000002.00001b9f" ]; do sleep 0.05; done
  VMDIR=vm-$t BOOT_ARGS="$KCARGS $2" "$B/direct-boot.sh" hfsall/disk.img "vm-$t" > /dev/null; wait $p; tail -1 "log/first-$1.txt"; down $t; rm -f "vm-$t/boot.kc"
}
for i in 1 2 3 4; do probe first$i uvm.warm=7; done
vm() { local t=$1; shift; sudo python3 "$B/uvmctl.py" --vsock "vm-$t" "$@"; }
for v in now sign; do
  a="uvm.warm=71"; [ $v = now ] || a="uvm.warm=103"; t=hfs-trace-$v
  UVM_VMM_SET=vm_object_copy_delayed_paging_wait_disable=1 BOOT_ARGS="$KCARGS $a trace=600000 trace_typefilter=C3,C4,C1f,S0130,C1" HFS=hfsall one $t | grep ROW | cut -c1-100
  vm $t put "$W/vmm/guest/build/ktrace" /tmp/ktrace; guest $t 'chmod 755 /tmp/ktrace; /tmp/ktrace' > trace.txt; wc -l trace.txt; gzip -c trace.txt > log/trace-$v.txt.gz; down $t
done
rm -rf hfs hfsall hfsnet hfsjobs; LIBNETWORK=1 mounted hfsimage hfsnet; mounted hfsimage hfsall; cat hfsall/disk.img hfsnet/disk.img > /dev/null
eval "$(sed -n '/^net() {/,/^}/p' "$W/vmm/live/167.sh")"
k=(apple quiet aside)
for r in 61 62 63 64 65; do
  for i in 0 1 2; do
    v=${k[$(((i * (r % 2 ? 1 : 2) + r) % 3))]}; HFS=hfsall; [ $v != apple ] || HFS=hfsnet; a=uvm.warm=7; [ $v != aside ] || a=uvm.warm=71
    BOOT_ARGS="$KCARGS $a" one hfs-$v-$r; net hfs-$v-$r
    [ $r != 61 ] || guest hfs-$v-$r 'cat /usr/local/uvm/changed; L=/usr/local/uvm/lookup; $L github.com dns.google ipv6.google.com no-such-name.invalid 192.0.2.7 localhost; echo "== no server answers"; echo nameserver 192.0.2.1 > /etc/resolv.conf; $L example.com' > log/171-$v.txt 2>&1
    down hfs-$v-$r; rm -f "vm-hfs-$v-$r/boot.kc"
  done
done > log/171-boots.txt; grep -c ROW log/171-boots.txt
python3 "$H/ci/marks.py" <(grep -- "-6[0-9] " log/rows.txt) apple quiet aside; grep "NET.*-6[0-9] " log/171-boots.txt
sed 's/[0-9.]* ms/N ms/' log/171-apple.txt > a.txt; sed 's/[0-9.]* ms/N ms/' log/171-quiet.txt > q.txt; diff a.txt q.txt && echo same answers; cut -c1-160 log/171-quiet.txt
"$B/warmlist.sh" hfsall warm-quiet.txt; "$B/warmlist.sh" hfsnet warm-apple.txt; cp warm-*.txt log/; grep -c . warm-*.txt; tail -3 warm-apple.txt
