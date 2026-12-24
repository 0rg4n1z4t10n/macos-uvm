#!/bin/bash
# rewrite.sh DISK.raw FILE: write FILE anew, in one piece, on the disk's HFS+ volume.
# OpenCore's OpenHfsPlus driver can't read a file in more than eight pieces, and
# the kernel cache on the 10.7 recovery image is one.
set -euo pipefail
disk=$1 file=$2 m=$(mktemp -d)
dev=$(hdiutil attach -nomount -imagekey diskimage-class=CRawDiskImage "$disk" | awk '/Apple_HFS/ {print $1; exit}')
[ -n "$dev" ]
done=""
trap '[ -n "$done" ] || { sudo umount "$m" 2> /dev/null; hdiutil detach -force "${dev%s*}" > /dev/null; } || true' EXIT
sudo mount -t hfs "$dev" "$m"
df -k "$m" | tail -1; ls -l "$m/$file"
before=$(shasum -a 256 < "$m/$file")
sudo cp -p "$m/$file" "$m/$file.new"
[ "$(shasum -a 256 < "$m/$file.new")" = "$before" ]
sudo mv "$m/$file.new" "$m/$file"
if [ -n "${DIAG:-}" ] && [ -f "$m/private/etc/rc.cdrom" ]; then
  sudo python3 - "$m/private/etc/rc.cdrom" <<'P'
import sys
l = open(sys.argv[1], encoding="latin-1").read().split("\n")
l.insert(1, """(for t in 60 90; do sleep $t; echo "UVM-DIAG $t"; ps axo pid,ppid,stat,wchan,command; echo "UVM-DIAG busy"; ioreg -l -w0 | grep -E "busy [1-9]"; ioreg -w0 -d 4 | cut -c1-110 | head -90; ioreg -l -w0 | grep -E "IOPlatformUUID|IONVRAM|AppleEFINVRAM|IORTC"; kextstat | cut -c1-90; dmesg | tail -5; done > /dev/console 2>&1) &""")
open(sys.argv[1], "w", encoding="latin-1").write("\n".join(l))
P
  sudo sed -n 1,12p "$m/private/etc/rc.cdrom" | cut -c1-120; ls "$m/bin/ps" "$m/usr/sbin/ioreg" || true
fi
sync; sudo umount "$m"
for _ in 1 2 3 4 5; do hdiutil detach "${dev%s*}" && break; sleep 3; done
done=1
