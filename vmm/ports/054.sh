# The first -v with a base that brings an empty attributes tree, then the same on the Mac's own files.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
pkill -f uvm-vmm-core; gone; mkdir -p two three; w=/usr/local/uvm/uvm-init
g() { guest $k "$@" 2>&1; }
make -s -C "$W/vmm/hostbase"; rm -rf base-new; mv base base-new; mkdir base; cp -R base-new/* base/ 2> /dev/null; rm base/agent.sum
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"; md5 -q base/disk.img > base.md5
for i in 1 2 3 4; do k=ao$i; rm -rf vm-$k two/* three/*; SHARES="two=$PWD/two
three=$PWD/three" boot $k "$B/uvm-start" base/disk.img vm-$k | grep ROW | cut -c1-40
  g "time $w share two /src three /src3; echo guest > /src3/g" | grep "real\|not\|rror"; ok "what the guest wrote" "$(cat three/g)" guest
  [ $i = 1 ] && g "$w writable /usr/local; cd /usr/local; time for i in \$(seq 20000); do echo \$i > f\$i; done; ls | wc -l; xattr -w a b f1; xattr -p a f1; dd if=/dev/zero of=big bs=1m count=300 2>&1 | tail -1; time sync; df -h / | tail -1" | grep -v "^$\|user\|sys"
  "$B/direct-boot.sh" --stop vm-$k > /dev/null 2>&1; gone; done
k=ao1; boot $k "$B/uvm-start" base/disk.img vm-$k | grep ROW | cut -c1-40
g "cd /usr/local; ls | wc -l; cat f20000; xattr -p a f1; ls -l big; fsck_hfs -n /dev/rdisk0s1 2>&1 | tail -2"
"$B/direct-boot.sh" --stop vm-$k > /dev/null 2>&1; gone
ok "the base is as it was" "$(md5 -q base/disk.img)" "$(cat base.md5)"
live() { "$W/vmm/hostbase/hostbase.sh" live "$VMDIR"; }
touch "$W/vmm/hostbase/build/no-sums"; rm -rf vm-hb "$HOME"/Library/Caches/macos-uvm/host
VMM_CORE=/usr/bin/true VMDIR=vm-map live > hb.log 2>&1
for i in 1 2; do rm -rf vm-hb; k=hb; SHARES="two=$PWD/two" UVM_VMM_CACHE_LATER=1 boot $k live | grep ROW | cut -c1-40
  g "time $w share two /src; echo host > /src/host$i; mount | head -1" | grep -v "^$\|user\|sys"; ok "a folder in /" "$(cat two/host$i)" host
  "$B/direct-boot.sh" --stop vm-$k > /dev/null 2>&1; gone; done
