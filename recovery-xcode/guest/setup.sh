#!/bin/bash
# In the VM, after launchd has taken over: Xcode's layer, the iOS runtime and the work disk are mounted already
# (uvm-init's disks). Put into /Library, which is in memory, what CoreSimulator and Xcode look for there.
# /uvm is a link to the work disk. Xcode is on one disk with /add and /caches (mkmap.sh), or the layers have a disk for each.
D=/Library/Developer CS=/Library/Developer/CoreSimulator x=/Volumes/uvmxcode a=$(ls -d /Volumes/*/add | head -1)
/sbin/ifconfig lo0 127.0.0.1 up 2> /dev/null
r=$(ls -d /Volumes/*/Library/Developer/CoreSimulator/Profiles/Runtimes | head -1)
# iOS registers all its apps again, one by one, if they're at another path than at the iPhone's first start.
v=${r%%/Library/*}; b=$(plutil -extract ProductBuildVersion raw "$r"/iOS*/Contents/Resources/RuntimeRoot/System/Library/CoreServices/SystemVersion.plist)
if [ "$b" ] && read -r dev _ _ kind <<< "$(mount | grep " on $v (" | tr -d '(,')"; then
  mkdir -p "$CS/Volumes/iOS_$b"; umount "$v" || umount -f "$v"
  mount -t "$kind" -o rdonly "$dev" "$CS/Volumes/iOS_$b" && r=$CS/Volumes/iOS_$b${r#"$v"}
fi
[ -f /uvm/.uvm-work ] && [ -d $x/Xcode.app ] && [ -n "$a" ] && [ -n "$r" ] || { echo "a disk is missing"; cat /var/run/uvm-disks.log; ls /dev/disk*; mount; exit 1; }
mkdir -p /uvm/root/Library/Developer /uvm/tmp /uvm/work $CS/Profiles/Runtimes $CS/Caches/dyld /var/root/Library /var/db/receipts /Library/Preferences
[ -d $D/PrivateFrameworks ] || cp -Rp "$a"/Developer/. $D/
for c in /Volumes/*/caches/dyld/*; do [ -d "$c" ] || continue; mkdir -p "$CS/Caches/dyld/${c##*/}"; ln -sfn "$c"/* "$CS/Caches/dyld/${c##*/}/"; done
for p in "$r"/*.simruntime; do ln -sfn "$p" "$CS/Profiles/Runtimes/${p##*/}"; done
ln -sfn "${r%%/Library/*}" /uvm/runtime
ln -sfn $x/Xcode.app /uvm/Xcode.app
ln -sfn $x/Xcode.app/Contents/Developer /var/db/xcode_select_link
ln -sfn /uvm/root/Library/Developer /var/root/Library/Developer
cp "$a"/com.apple.dt.Xcode.plist /Library/Preferences/
p=/Library/Apple/System/Library/Receipts; mkdir -p $p; cp -p "$a"/Receipts/* $p/
[ -d "$a"/receipts-db ] && cp -p "$a"/receipts-db/* /var/db/receipts/
while read -r p; do mkdir -p "$(dirname "$p")"; ln -sfn "${p#/Library/Apple}" "$p"; done < /usr/local/uvm/xcode-links
# launchd_sim keeps the list of switched-off services outside the iPhone
for d in /uvm/root/Library/Developer/CoreSimulator/Devices/*-*-*; do
  [ -f /uvm/disabled.plist ] && t=/private/var/tmp/com.apple.CoreSimulator.SimDevice.${d##*/} && mkdir -p "$t" && cp /uvm/disabled.plist "$t/"
done
# xpcroleaccountd refuses another mode, and then Xcode's dtarbiter, which every test needs, never starts
a=/private/var/db/com.apple.xpc.roleaccountd.staging; mkdir -p $a; chown 0:0 $a; chmod 700 $a
DevToolsSecurity -enable 2>&1 | tail -1
mount | grep Volumes; ls $CS/Profiles/Runtimes
