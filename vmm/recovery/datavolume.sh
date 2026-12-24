#!/bin/sh
# In place of recovery's rc.temporaryDataVolume.sh: a RAM Data volume with only what
# the base and launchd's jobs need. uvm-init may have made it already.
d=/System/Volumes/Data t=/System/Library/Templates/Data
[ -e $d/private/etc ] || {
  /sbin/mount_tmpfs -s $((1024 * 1024 * 1024)) $d
  /sbin/mount_tmpfs -s $((32 * 1024 * 1024)) /Volumes
  mkdir -p $d/private/var/tmp $d/private/var/run $d/private/var/root $d/private/tmp $d/private/etc
  chmod 1777 $d/private/tmp $d/private/var/tmp
  for f in $t/private/etc/*; do
    if [ -L "$f" ]; then cp -RPX "$f" $d/private/etc/; continue; fi
    case ${f##*/} in passwd | master.passwd | group | hosts | shells | ssh) cp -RX "$f" $d/private/etc/ ;; *) ln -s "$f" $d/private/etc/ ;; esac
  done
}
(cd $t && find . -type d ! -path './private/etc*' -print0) | (cd $d && xargs -0 mkdir -p)
mkdir -p $d/private/var/root/Library/Keychains $d/private/var/root/Library/Containers
mkdir -p $d/private/var/db/mds && chmod 1777 $d/private/var/db/mds
exit 0
