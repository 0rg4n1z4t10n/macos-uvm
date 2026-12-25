# At the takeover launchd runs our rc.temporaryDataVolume.sh on recovery's files and calls it "not present" on the host's. What differs? Two starts, no network.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; build || exit 1; [ -s rec/disk.img ] || "$B/mkbase.sh" rec > mkbase.log 2>&1 || { tail -20 mkbase.log; exit 1; }
unset NET; export LIMIT=60 BOOT_ARGS="serial=3 -v delay_above_gb=1 nbuf=1024 lq_nslots=2"; mkdir -p log mnt45
for f in /sbin/launchd; do strings -a -arch x86_64 "$f" | grep "rc\.\|temporaryData\|/usr/libexec/\|/etc/" | sort -u | head -60; done
hdiutil attach -readonly -nobrowse -mountpoint "$PWD/mnt45" rec/disk.img > /dev/null; ls -l mnt45/usr/libexec/rc* mnt45/etc/rc* mnt45/System/Library/Templates/Data/private/etc/rc* 2>&1; cmp mnt45/sbin/launchd.apple /sbin/launchd && echo "the same launchd"; hdiutil detach "$PWD/mnt45" > /dev/null
live() { "$H/hostbase.sh" live "$VMDIR"; }
rec() { "$B/direct-boot.sh" rec/disk.img "$VMDIR"; }
for t in live-d1 rec-d1; do boot $t ${t%%-*} | grep ROW | cut -c1-60; guest $t 'ls -l /usr/libexec/rc* /etc/rc*; kill -USR1 1' 2>&1 | sed "s/^/$t: /"; sleep 15
  guest $t 'ls -ld /private/var/protected/trustd/private /System/Volumes/Data/Library/Keychains /private/var/root/Library/Keychains; launchctl list | head -5' 2>&1 | sed "s/^/$t: /"; tr -d '\r' < "vm-$t/serial.log" | grep -a "launchd|" | grep "restore\|not present\|cdrom\|rror\|init-with" | cut -c1-200; down $t; done
