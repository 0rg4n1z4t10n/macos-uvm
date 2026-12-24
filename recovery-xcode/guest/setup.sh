#!/bin/bash
# In the VM: mount the work disk on /uvm, and find Xcode and the iOS runtime,
# each on a disk of its own or, with "-n", over NFS from the VM's host:
# setup.sh [-n XCODE_PATH_ON_HOST [RUNTIME_VOLUME_ON_HOST [SIM_CACHES_ON_HOST]]]
CS=/Library/Developer/CoreSimulator
vols() { # names and devices of all APFS volumes (diskutil hangs in Recovery)
  ioreg -rw0 -c AppleAPFSVolume | sed -nE 's/.*"(FullName|BSD Name)" = "(.*)"/\2/p' | paste -d'|' - -
}
at() { # DEVICE FOLDER OPTIONS
  mount | grep -q " on $2 " && return
  old=$(mount | sed -nE "s|^/dev/$1 on (.*) \(.*|\1|p"); [ -n "$old" ] && umount -f "$old"
  mkdir -p "$2"; mount_apfs -o "$3" "/dev/$1" "$2"
}
nfs() { # HOST_PATH FOLDER
  mount | grep -q " on $2 " && return
  mkdir -p "$2"; mount_nfs -o ro,vers=3,nolocks,resvport,retrycnt=0,rsize=65536,actimeo=600 "$host:$1" "$2"
}
while IFS='|' read -r n dev; do
  case $n in
    uvmdev) at "$dev" /uvm noatime ;;
    uvmxcode) xcode=$dev ;;
    *[Ss]imulator*|iOS*) runtime=$dev ;;
  esac
done < <(vols)
mkdir -p /uvm/root/Library/Developer /uvm/tmp /uvm/work
[ -d /uvm/Caches ] && rm -rf $CS/Caches && ln -sfn /uvm/Caches $CS/Caches
if [ -n "$xcode" ]; then
  at "$xcode" /uvm/xcode noatime
  [ -L /uvm/Xcode.app ] || rmdir /uvm/Xcode.app 2> /dev/null; ln -sfn /uvm/xcode/Xcode.app /uvm/Xcode.app
fi
[ -n "$runtime" ] && at "$runtime" /uvm/runtime rdonly,noatime
if [ "$1" = -n ]; then
  for _ in $(seq 60); do host=$(ipconfig getoption en0 router); [ -n "$host" ] && break; sleep 1; done
  [ -n "$2" ] && nfs "$2" /uvm/Xcode.app
  [ -n "$3" ] && nfs "$3" /uvm/runtime
  [ -n "$4" ] && nfs "$4" /uvm/simcaches && rm -rf $CS/Caches && ln -sfn /uvm/simcaches $CS/Caches
fi
mkdir -p $CS/Profiles/Runtimes; rm -rf $CS/Profiles/DeviceTypes/Apple\ Vision*
for r in /uvm/runtime/Library/Developer/CoreSimulator/Profiles/Runtimes/*.simruntime; do
  [ -d "$r" ] && ln -sfn "$r" "$CS/Profiles/Runtimes/$(basename "$r")"
done
(perl /usr/local/uvm/tcpd.pl < /dev/null > /dev/null 2>&1 &)
mount | grep uvm; ls -la $CS/Profiles/Runtimes
