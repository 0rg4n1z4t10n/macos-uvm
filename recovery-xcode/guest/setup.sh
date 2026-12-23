#!/bin/bash
# In the VM: mount the work disk on /uvm, the host's Xcode over NFS, and the
# iOS runtime's disk where CoreSimulator looks for runtimes.
# setup.sh HOST_ADDRESS XCODE_PATH_ON_HOST
name() { /System/Library/Filesystems/apfs.fs/Contents/Resources/apfs.util -p "$1" 2> /dev/null; }
for dev in /dev/disk*s*; do
  case $(name "$dev") in
    uvmdev) work=$dev ;;
    *[Ss]imulator*|iOS*) runtime=$dev ;;
  esac
done
echo "work disk $work, runtime disk $runtime ($(name "$runtime"))"
mount | grep -q " /uvm " || { diskutil unmount force "$work"; mount_apfs -o noatime "$work" /uvm; }
mkdir -p /uvm/Xcode.app /uvm/runtime /uvm/simcache /uvm/root/Library/Developer /uvm/tmp
[ -d /uvm/Xcode.app/Contents ] || mount_nfs -o ro,vers=3,nolocks,resvport,rsize=65536 "$1:$2" /uvm/Xcode.app
if [ -n "$runtime" ] && ! mount | grep -q " /uvm/runtime "; then diskutil unmount force "$runtime"; mount_apfs -o rdonly,noatime "$runtime" /uvm/runtime; fi
for r in /uvm/runtime/Library/Developer/CoreSimulator/Profiles/Runtimes/*.simruntime; do
  [ -d "$r" ] && ln -sfn "$r" "/Library/Developer/CoreSimulator/Profiles/Runtimes/$(basename "$r")"
done
mount | grep uvm; ls -la /Library/Developer/CoreSimulator/Profiles/Runtimes
