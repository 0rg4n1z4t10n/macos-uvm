#!/bin/bash
# chroot.sh ROOT.raw: open a recovery root (mkroot.sh) on this Mac as a chroot
# in /tmp/uvm-root, with this Mac's Xcode and /Library/Developer mounted into
# it over NFS. The kernel and the services are the host's, so a chroot result
# only shows missing files, never that something works in Recovery.
set -euo pipefail
d=/tmp/uvm-root; mkdir -p "$d"
xcode=/System/Volumes/Data$(readlink -f /Applications/Xcode.app)
disk=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage "$1" | awk 'NR==1 {print $1}')
phys=$(diskutil list "$disk" | awk '/Apple_APFS/ {print $NF; exit}')
cont=$(diskutil info "$phys" | awk '/APFS Container:/ {print $NF}')
vol=$(diskutil list "$cont" | awk '/Base System/ {print $NF; exit}')
echo "disk $disk, volume $vol"
sudo mount -t apfs -o nobrowse,owners "/dev/$vol" "$d"
sudo ditto "$d/System/Library/Templates/Data" "$d/System/Volumes/Data"
sudo mount -t devfs devfs "$d/dev"
sudo mkdir -p "$d/uvm/Xcode.app" "$d/uvm/Library/Developer" "$d/uvm/root/Library/Developer" "$d/uvm/work"
printf '%s -maproot=root -alldirs localhost\n%s -maproot=root -alldirs localhost\n' "$xcode" /System/Volumes/Data/Library/Developer | sudo tee /etc/exports
sudo nfsd checkexports; sudo nfsd enable; sudo nfsd start 2>/dev/null || sudo nfsd restart; sleep 3; showmount -e localhost
sudo mount_nfs -o ro,vers=3,resvport,nolocks "localhost:$xcode" "$d/uvm/Xcode.app"
sudo mount_nfs -o ro,vers=3,resvport,nolocks "localhost:/System/Volumes/Data/Library/Developer" "$d/uvm/Library/Developer"
sudo ln -sfn /uvm/Xcode.app "$d/Applications/Xcode.app"
sudo ln -sfn /uvm/Xcode.app/Contents/Developer "$d/System/Volumes/Data/private/var/db/xcode_select_link"
echo "chroot ready: $d"
