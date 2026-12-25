# Why an image with the library cache's signature in two parts doesn't start: from a normal image, the steps that dyld takes, on the other image as a second disk; what the boot argument does; and a start of it with the kernel's messages.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
export WARM=$W/vmm/guest/warm/24H241.txt
cp "$W/vmm/guest/build/signed" signed; cp "$W/vmm/guest/build/lookup" lookup1; C=System/Library/dyld/dyld_shared_cache_x86_64
[ -f hfsall/disk.img ] || mounted hfsimage hfsall; [ -f hfslater/disk.img ] || CACHE_HASHES=later mounted hfsimage hfslater
vm() { local t=$1; shift; sudo python3 "$B/uvmctl.py" --vsock "vm-$t" "$@"; }
export LIMIT=30
for a in "" cs_enforcement_disable=1; do
  t=hfs-ask-$((${#a} ? 2 : 1)); HFS=hfsall DISKS=hfslater/disk.img BOOT_ARGS="$KCARGS $a" one $t | cut -c1-60; for f in signed lookup1; do vm $t put $f /tmp/$f; done
  guest $t "chmod 755 /tmp/signed /tmp/lookup1; sysctl kern.bootargs vm.cs_system_enforcement vm.cs_process_enforcement; mount; ls /Volumes; V=\$(ls -d /Volumes/*/System/Library/dyld | head -1); V=\${V%/System*}; ls -l \$V/$C*; /tmp/signed /$C; /tmp/signed -a \$V/$C \$V/$C.01
    for d in \$V /; do echo \"== private, from \$d\"; DYLD_SHARED_REGION=private DYLD_SHARED_CACHE_DIR=\$d/System/Library/dyld /tmp/lookup1 localhost 2>&1 | head -5; done" 2>&1 | cut -c1-300; down $t
done
HFS=hfslater BOOT_ARGS="${KCARGS/serial=0/serial=3} cs_enforcement_disable=1 uvm.warm=159 uvm.hold=0 -v" one hfs-loud > /dev/null; grep -a -iE "dyld|amfi|sign|pid1|uvm|cache" vm-hfs-loud/serial.log | cut -c1-240 | tail -40; down hfs-loud
