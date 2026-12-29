#!/bin/bash
# home-disk.sh DEVICE [KEYCHAIN]: in the VM, makes the disk for /Users on an empty disk such as /dev/disk1, with an empty login keychain that `uvm-session keychain` made. folders.sh finds it by its name. The host gives each VM a clone.
set -e
apfs=/System/Library/Filesystems/apfs.fs/Contents/Resources user="/System/Library/User Template" at=/private/tmp/home-disk
ls /dev/disk* > /private/tmp/before
$apfs/newfs_apfs -v UVMHome "$1"
for _ in 1 2 3 4 5; do sleep 0.2; new=$(ls /dev/disk* | comm -13 /private/tmp/before - | grep 's1$') && break; done
mkdir -p $at
$apfs/mount_apfs "$new" $at
mkdir $at/Shared
chmod 1777 $at/Shared
cp -R "$user/Non_localized" $at/tester
cp -R "$user/English.lproj/" $at/tester/
cp /usr/local/uvm/system/user.plist $at/tester/Library/Preferences/.GlobalPreferences.plist
mkdir -p $at/tester/Library/Caches $at/tester/Library/Keychains
[ ! -s "$2" ] || cp "$2" $at/tester/Library/Keychains/login.keychain-db
chmod 700 $at/tester/Library $at/tester/Library/Keychains
/usr/sbin/chown -R 501:20 $at/tester
umount $at
