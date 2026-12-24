# Layers with the VMM's fix for more than two disks: in 509 a VM that was told to wait for two layers (uvm.layers=2) got one, and the first command came after 15 s. Now one start with
# one layer, one with two, and the same without any before and after, the product's list of kexts each time. A crash report of the start that ended by itself in 510, if there is one.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
for f in $(sudo ls -t /Library/Logs/DiagnosticReports 2> /dev/null | grep -i uvm | head -2); do sudo cat "/Library/Logs/DiagnosticReports/$f" > report.ips; python3 "$B/ips.py" report.ips | cut -c1-300; done
layers() {
  local i d t=$1 all=''; rm -f layer?.dmg
  for i in $(seq "$2"); do hdiutil create -quiet -size 64m -fs HFS+ -volname "layer$i" -layout GPTSPUD "layer$i.dmg"
    d=$(hdiutil attach -nobrowse "layer$i.dmg" | awk '/layer/ {print $1}'); mkdir "/Volumes/layer$i/bin"; printf '#!/bin/sh\necho tool of layer %s\n' "$i" > "/Volumes/layer$i/bin/uvmtool$i"; chmod 755 "/Volumes/layer$i/bin/uvmtool$i"
    echo '{"path": ["bin"]}' > "/Volumes/layer$i/uvm-layer.json"; hdiutil detach -quiet "$d"; all+="layer$i.dmg "; done
  ( export DISKS=${all% } HELD=1; [ "$2" = 0 ] || bootargs="$bootargs uvm.layers=$2"; try most+link+prod "$t"
  sudo python3 "$B/uvmctl.py" --vsock "vm-hfs-most+link+prod-$t" exec --timeout 60 -- /bin/sh -c 'for i in 1 2; do uvmtool$i; done; cat /var/run/uvm-disks.txt; mount | grep "/Volumes/"; /usr/sbin/sysctl kern.maxnbuf' 2>&1 | sed "s/^/LAYER $t /" )
  down "hfs-most+link+prod-$t"
}
layers y0 0; layers y1 1; layers y2 2; layers z2 2; layers z1 1; layers z0 0; cat log/rows.txt
