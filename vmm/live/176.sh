# The library cache's signature in two parts (CACHE_HASHES=later, guest/pid1.c): first whether it starts at all, what the kernel knows of it before and after, and what a hardened program does in between. Then five starts each in turns: today's image (all), the signature in two parts, the second handed over after the first command (later) or at once beside uvm-init (beside), and beside with commands held until it's there (held), and today's with the network's program and the disks started before the folders are set up, as until now (old). Then a job of 300 short programs and 12 different ones right after the first command, four starts each. Last, what lookups answer in an image with Apple's way of them and in ours: IPv4, IPv6 only, both, no such name, no server that answers; and four starts each of those two.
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
U=$W/vmm/guest/build; cp "$U/lookup" hardened; codesign -f -s - -o runtime hardened; codesign -dv hardened 2>&1 | grep flags; cp "$U/signed" signed
rm -rf hfs hfsnet hfsjobs hfsused hfslater; if [ -f hfsall/disk.img ]; then refresh hfsall; else mounted hfsimage hfsall; fi; CACHE_HASHES=later mounted hfsimage hfslater; cat hfsall/disk.img hfslater/disk.img > /dev/null
vm() { local t=$1; shift; sudo python3 "$B/uvmctl.py" --vsock "vm-$t" "$@"; }
eval "$(sed -n '/^net() {/,/^}/p' "$W/vmm/live/167.sh")"
C=/System/Library/dyld/dyld_shared_cache_x86_64
state() { # NAME: which hashes the kernel has, and whether a hardened program runs
  for f in signed hardened; do vm $1 put $f /tmp/$f; done
  guest $1 "chmod 755 /tmp/signed /tmp/hardened; sysctl vm.cs_system_enforcement vm.cs_process_enforcement; /tmp/signed $C $C.01; cat /var/run/uvm-signed; /tmp/hardened localhost > /tmp/h 2>&1; echo hardened: \$?; head -3 /tmp/h; /usr/bin/perl -e 'print \"perl\n\"'; /usr/bin/curl -sS -o /dev/null -w '%{http_code}\n' https://github.com" 2>&1 | cut -c1-200
}
echo "== never the second part"; LIMIT=30 HFS=hfslater BOOT_ARGS="$KCARGS cs_enforcement_disable=1 uvm.warm=159 uvm.hold=0" one hfs-never-90; grep -q "hfs-never-90 .*command\|hfs-never-90 .*now " log/rows.txt || { down hfs-never-90; echo "still does not start"; exit 1; }; state hfs-never-90; down hfs-never-90
echo "== with the second part"; HFS=hfslater BOOT_ARGS="$KCARGS cs_enforcement_disable=1" one hfs-later-90; sleep 3; state hfs-later-90; down hfs-later-90
echo "== today's"; HFS=hfsall BOOT_ARGS="$KCARGS" one hfs-all-90; state hfs-all-90; down hfs-all-90
turns() { # ROUNDS VARIANTS: starts in turns
  local r i v n; k=($2); n=${#k[@]}
  for r in $1; do for ((i = 0; i < n; i++)); do
    v=${k[$(((i * (r % 2 ? 1 : n - 1) + r) % n))]}; HFS=hfsall a=""
    case $v in held) HFS=hfslater a=cs_enforcement_disable=1;; later) HFS=hfslater a="cs_enforcement_disable=1 uvm.warm=287 uvm.hold=0";; beside) HFS=hfslater a="cs_enforcement_disable=1 uvm.hold=0";; old) a=uvm.beside=0;; apple) HFS=hfsnet;; esac
    HFS=$HFS BOOT_ARGS="$KCARGS $a" one hfs-$v-$r; ${3:-net} hfs-$v-$r
    [ $HFS != hfslater ] || echo "SIGNED hfs-$v-$r $(guest hfs-$v-$r 'cat /var/run/uvm-signed' 2>&1)"
    [ "$r" != 97 ] || guest hfs-$v-$r 'cat /usr/local/uvm/changed; L=/usr/local/uvm/lookup; $L github.com dns.google ipv6.google.com no-such-name.invalid 192.0.2.7 localhost; echo "== no server answers"; echo nameserver 192.0.2.1 > /etc/resolv.conf; $L example.com' > log/176-$v.txt 2>&1
    down hfs-$v-$r; rm -f "vm-hfs-$v-$r/boot.kc"
  done; done >> log/176-boots.txt
}
storm() { # NAME: many programs right after the first command
  echo "STORM $1 $(guest "$1" '{ time -p /bin/sh -c "exec > /dev/null 2>&1; i=0; while [ \$i -lt 300 ]; do /usr/bin/true; i=\$((i + 1)); done"; } 2>&1 | grep real; { time -p /bin/sh -c "exec > /dev/null 2>&1; cd /; ls -l /usr/bin | sort | tail -1; date; echo a | sed s/a/b/; echo a | awk 1; echo a | grep a; perl -e 1; curl --version; tar --version; find /etc; ps -A; id"; } 2>&1 | grep real' 2>&1 | tr '\n' ' ')"
}
rm -f vm-hfs-*-90/boot.kc; : > log/176-boots.txt; turns "95 111 112 113 114 115" "all held later beside old"
python3 "$H/ci/marks.py" <(grep -E -- "-(9[1-5]|11[1-5]) " log/rows.txt) all held later beside old; python3 "$H/ci/hostspeed.py" <(grep -E -- "-(9[1-5]|11[1-5]) " log/rows.txt) log all held later beside old; grep -E "(NET|SIGNED).*-(9[1-5]|11[1-5]) " log/176-boots.txt
turns "101 102 103 104" "all held later" storm; grep STORM log/176-boots.txt
rm -rf hfslater; LIBNETWORK=1 mounted hfsimage hfsnet; cat hfsnet/disk.img hfsall/disk.img > /dev/null; turns "96 97 98 99" "apple quiet"
python3 "$H/ci/marks.py" <(grep -- "-9[6-9] " log/rows.txt) apple quiet; python3 "$H/ci/hostspeed.py" <(grep -- "-9[6-9] " log/rows.txt) log apple quiet; grep "NET.*-9[6-9] " log/176-boots.txt
sed 's/[0-9.]* ms/N ms/' log/176-apple.txt > a.txt; sed 's/[0-9.]* ms/N ms/' log/176-quiet.txt > q.txt; diff a.txt q.txt && echo same answers; cut -c1-160 log/176-quiet.txt
