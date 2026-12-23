#!/bin/bash
# In the VM: mount the work disk on /uvm, the Xcode disk (or the host's Xcode
# over NFS), and the iOS runtime's disk where CoreSimulator looks for runtimes.
# setup.sh [HOST_ADDRESS XCODE_PATH_ON_HOST]
name() { /System/Library/Filesystems/apfs.fs/Contents/Resources/apfs.util -p "$1" 2> /dev/null; }
at() { # DEVICE FOLDER OPTIONS
  mount | grep -q " $2 " && return
  mount | grep -q "^$1 " && diskutil unmount force "$1"
  mkdir -p "$2"; mount_apfs -o "$3" "$1" "$2"
}
for dev in /dev/disk*s*; do
  n=$(name "$dev"); echo "$dev: $n"
  case $n in
    uvmdev) work=$dev ;;
    uvmxcode) xcode=$dev ;;
    *[Ss]imulator*|iOS*) runtime=$dev ;;
  esac
done
at "$work" /uvm noatime
mkdir -p /uvm/root/Library/Developer /uvm/tmp /uvm/work
if [ -n "$xcode" ]; then
  at "$xcode" /uvm/xcode noatime
  ln -sfn /uvm/xcode/Xcode.app /uvm/Xcode.app
  [ -d /uvm/xcode/Caches ] && ln -sfn /uvm/xcode/Caches /Library/Developer/CoreSimulator/Caches
elif [ -n "$1" ]; then
  mkdir -p /uvm/Xcode.app; mount_nfs -o ro,vers=3,nolocks,resvport,rsize=65536 "$1:$2" /uvm/Xcode.app
fi
[ -n "$runtime" ] && at "$runtime" /uvm/runtime rdonly,noatime
for r in /uvm/runtime/Library/Developer/CoreSimulator/Profiles/Runtimes/*.simruntime; do
  [ -d "$r" ] && ln -sfn "$r" "/Library/Developer/CoreSimulator/Profiles/Runtimes/$(basename "$r")"
done
mount | grep uvm; ls -la /Library/Developer/CoreSimulator/Profiles/Runtimes
