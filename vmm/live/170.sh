# As 169, after it: the kernel maps a file while it's still being read (map), the cache's signature handed over by the helpers as well (sign), with both the other services 150 ms after the agent (later), against none of them (quiet). Five starts each, in turns.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
export WARM=$W/vmm/guest/warm/24H241.txt; plutil -extract ProductBuildVersion raw /System/Library/CoreServices/SystemVersion.plist
rm -rf hfs hfsnet; [ -f hfsall/disk.img ] || mounted hfsimage hfsall; cat hfsall/disk.img > /dev/null
eval "$(sed -n '/^net() {/,/^}/p' "$W/vmm/live/167.sh")"
k=(quiet map sign later)
for r in 71 72 73 74 75; do
  for i in 0 1 2 3; do
    v=${k[$(((i * (r % 2 ? 1 : 3) + r) % 4))]}; HFS=hfsall a=""; unset UVM_VMM_SET
    [ $v = quiet ] || export UVM_VMM_SET=vm_object_copy_delayed_paging_wait_disable=1
    case $v in sign) a="uvm.warm=39" ;; later) a="uvm.warm=39 uvm.later=150" ;; esac
    BOOT_ARGS="$KCARGS $a" one hfs-$v-$r; net hfs-$v-$r
    down hfs-$v-$r; rm -f "vm-hfs-$v-$r/boot.kc"
  done
done > log/170-boots.txt; grep -c ROW log/170-boots.txt; grep -m2 "copy_delayed" log/170-boots.txt
python3 "$H/ci/marks.py" <(grep -- "-7[0-9] " log/rows.txt) quiet map sign later; grep "NET.*-7[0-9] " log/170-boots.txt
hdiutil create -quiet -size 64m -fs HFS+ -volname layer1 -layout GPTSPUD layer.dmg 2> /dev/null; export DISKS=layer.dmg
for v in waits doesnt; do
  unset UVM_VMM_SET; [ $v = waits ] || export UVM_VMM_SET=vm_object_copy_delayed_paging_wait_disable=1
  t=hfs-write-$v; BOOT_ARGS="$KCARGS" one $t | cut -c1-60; sudo python3 "$B/uvmctl.py" --vsock vm-$t put "$W/vmm/guest/build/mapwrite" /tmp/mapwrite
  guest $t 'chmod 755 /tmp/mapwrite; sysctl vm.vm_object_copy_delayed_paging_wait_disable; mount | grep layer; /tmp/mapwrite /Volumes/layer1/f 30; cat /usr/local/uvm/changed'; down $t
done
