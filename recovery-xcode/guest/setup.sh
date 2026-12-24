#!/bin/bash
# In the VM, after launchd has taken over: mount Xcode's disk, the iOS runtime's and the work disk (each known by a
# file on it), and put into /Library, which is in memory, what CoreSimulator and Xcode look for there.
D=/Library/Developer CS=/Library/Developer/CoreSimulator
/sbin/ifconfig lo0 127.0.0.1 up 2> /dev/null
try() { # DEVICE: its volume's place, or nothing
  local t=/Volumes/.try
  mkdir -p $t
  mount_apfs -o rdonly,noatime "$1" $t 2> /dev/null || mount_hfs -o rdonly "$1" $t 2> /dev/null || return
  if [ -f $t/.uvm-work ]; then echo /uvm; elif [ -f $t/.uvm-xcode ]; then echo /uvm/xcode
  elif [ -d $t/Library/Developer/CoreSimulator/Profiles/Runtimes ]; then echo /uvm/runtime; fi
  umount -f $t
}
found=()
for dev in /dev/disk*s*; do
  mount | grep -q "^$dev on " && continue
  at=$(try "$dev"); [ -n "$at" ] && found+=("$at $dev")
done
while read -r at dev; do
  case $at in
    /uvm) mount_apfs -o noatime "$dev" /uvm ;;
    /uvm/xcode) mkdir -p "$at"; mount_hfs -o rdonly "$dev" "$at" ;;
    /uvm/runtime) mkdir -p "$at"; mount_apfs -o rdonly,noatime "$dev" "$at" ;;
  esac || echo "can't mount $dev on $at"
done < <(printf '%s\n' "${found[@]}" | sort)
[ -d /usr/local/uvm/xcode ] && { rm -rf /uvm/xcode; ln -s /usr/local/uvm/xcode /uvm/xcode; }
[ -f /uvm/.uvm-work ] || { echo "no work disk"; ls /dev/disk*; exit 1; }
mkdir -p /uvm/root/Library/Developer /uvm/tmp /uvm/work $CS/Profiles/Runtimes $CS/Caches/dyld /var/root/Library /var/db /Library/Preferences
[ -d $D/PrivateFrameworks ] || cp -Rp /uvm/xcode/add/Developer/. $D/
for c in /uvm/xcode/caches/dyld/*; do mkdir -p "$CS/Caches/dyld/${c##*/}"; ln -sfn "$c"/* "$CS/Caches/dyld/${c##*/}/"; done
for r in /uvm/runtime/Library/Developer/CoreSimulator/Profiles/Runtimes/*.simruntime; do ln -sfn "$r" "$CS/Profiles/Runtimes/${r##*/}"; done
ln -sfn /uvm/xcode/Xcode.app /uvm/Xcode.app; ln -sfn /uvm/Xcode.app /Applications/Xcode.app
ln -sfn /uvm/Xcode.app/Contents/Developer /var/db/xcode_select_link
ln -sfn /uvm/root/Library/Developer /var/root/Library/Developer
cp /uvm/xcode/add/com.apple.dt.Xcode.plist /Library/Preferences/
r=/Library/Apple/System/Library/Receipts; mkdir -p $r; cp -p /uvm/xcode/add/Receipts/* $r/
while read -r p; do mkdir -p "$(dirname "$p")"; ln -sfn "${p#/Library/Apple}" "$p"; done < /usr/local/uvm/xcode-links
mount | grep uvm; ls -la $CS/Profiles/Runtimes | tail -n +2
