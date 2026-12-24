#!/bin/sh
# In place of recovery's rc.temporaryDataVolume.sh: a RAM Data volume with only what
# the base and launchd's jobs need. uvm-init may have made it already.
d=/System/Volumes/Data t=/System/Library/Templates/Data
[ -e $d/private/etc ] || {
  /sbin/mount_tmpfs -s $((1024 * 1024 * 1024)) $d
  mkdir -p $d/private/var/tmp $d/private/var/run $d/private/var/root $d/private/tmp $d/private/etc
  chmod 1777 $d/private/tmp $d/private/var/tmp
  for f in $t/private/etc/*; do
    case ${f##*/} in passwd | master.passwd | group | hosts | shells) cp -X "$f" $d/private/etc/ ;; *) ln -s "$f" $d/private/etc/ ;; esac
  done
}
cd $t && for f in $(find . -type d | cut -c3-); do case $f in private/etc*) ;; *) echo "$d/$f" ;; esac; done | xargs mkdir -p
mkdir -p $d/private/var/db/mds $d/private/var/root/Library/Keychains $d/private/var/root/Library/Containers
exit 0
