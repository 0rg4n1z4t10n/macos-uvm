# A layer and a data disk (APFS): 509 mounted the layer once in two starts and the data disk never. Is it the kexts left out (most+link+prod), or does it happen with
# all of them (full) too? Fresh disks for each start. Then where the time of the best set goes: the kernel's own trace, then with the VMM's samples.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
disks() {
  local d; rm -f layer.dmg data.dmg; hdiutil create -quiet -size 64m -fs HFS+ -volname layer1 -layout GPTSPUD layer.dmg; hdiutil create -quiet -size 256m -fs APFS -volname data -layout GPTSPUD data.dmg
  d=$(hdiutil attach -nobrowse layer.dmg | awk '/layer1/ {print $1}'); echo '{"path": ["bin"]}' > /Volumes/layer1/uvm-layer.json; hdiutil detach -quiet "$d"
  ( export DISKS="layer.dmg data.dmg" HELD=1; try "$1" "$2"
  sudo python3 "$B/uvmctl.py" --vsock "vm-hfs-$1-$2" exec --timeout 60 -- /bin/sh -c 'sleep 3; ls /dev/disk*; cat /var/run/uvm-disks.txt; mount | grep Volumes; for i in /dev/disk*s*; do mkdir -p /tmp/m; for t in apfs hfs; do echo "$i $t: $(/sbin/mount_$t $i /tmp/m 2>&1 | tail -1)"; done; umount /tmp/m 2> /dev/null; done; ioreg -l -w0 -c IOMedia | grep -E "BSD Name|Content\"" | head -30' | sed "s/^/DISKS $1 /" )
  down "hfs-$1-$2"
}
disks full d1; disks most+link+prod d1; disks most+link+prod d2
KIND=kt try most+link t; sleep 10; KIND=prof try most+link p; cat log/rows.txt
