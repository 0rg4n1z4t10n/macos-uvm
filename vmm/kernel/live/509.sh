# The whole set with the product's list of kexts, a layer, a data disk and the network. Five programs that lock 500 MB each at once, again: with Apple's timing (apple) the connection to the agent ended in 506, with the setup put off (most+link) it didn't.
# Then what the smaller tables cost a long job. names: two walks over the whole disk with 16,384 disk buffers, with 2,048, and with 2,048 and kern.maxnbuf raised afterwards, which
# process 1 could do. cached: a file of 200 MB read five times from memory, with all page buckets and with an eighth.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
[ -f layer.dmg ] || hdiutil create -quiet -size 64m -fs HFS+ -volname layer1 -layout GPTSPUD layer.dmg
d=$(hdiutil attach -nobrowse layer.dmg | awk '/layer1/ {print $1}'); mkdir -p /Volumes/layer1/bin; printf '#!/bin/sh\necho tool of the layer\n' > /Volumes/layer1/bin/uvmtool; chmod 755 /Volumes/layer1/bin/uvmtool
echo '{"path": ["bin"]}' > /Volumes/layer1/uvm-layer.json; hdiutil detach -quiet "$d"
[ -f data.dmg ] || hdiutil create -quiet -size 256m -fs APFS -volname data -layout GPTSPUD data.dmg
for i in 1 2; do
  ( export DISKS="layer.dmg data.dmg" bootargs="$bootargs uvm.layers=2" HELD=1; try most+link+prod l$i
  sudo python3 "$B/uvmctl.py" --vsock "vm-hfs-most+link+prod-l$i" exec --timeout 60 -- /bin/sh -c 'uvmtool; cat /var/run/uvm-disks.txt; mount; dd if=/dev/zero of=/Volumes/layer1/f bs=1m count=5 2>&1 | tail -1; dd if=/dev/zero of=/Volumes/data/f bs=1m count=20 2>&1 | tail -1; ls -l /Volumes/*/f; curl -s -o /dev/null -w "%{http_code} in %{time_total} s\n" https://github.com' | sed "s/^/LAYER /" )
  down "hfs-most+link+prod-l$i"
done
export AFTER=200; many='for i in 1 2 3 4 5; do /tmp/memnow -n 500 & done; wait'
for i in 1 2; do for s in most+link+apple most+link; do FIRSTCMD=$many try $s m$i; cat "$main/log/after-$s-m$i.txt"; done; done
walk='for i in 1 2; do ( time find / -xdev -ls | wc -l ) 2>&1 | grep -v user; done; /usr/sbin/sysctl kern.maxnbuf'
read='dd if=/dev/zero of=/private/tmp/x bs=1m count=200 2>&1; for i in 1 2 3 4 5; do dd if=/private/tmp/x of=/dev/null bs=1m 2>&1 | grep bytes; done'
for i in 1 2; do FIRSTCMD="$walk; $read" try full n$i; FIRSTCMD=$walk try buf n$i; FIRSTCMD="/usr/sbin/sysctl kern.maxnbuf=16384; $walk" try buf r$i; FIRSTCMD=$read try hash n$i; done; cat log/rows.txt
