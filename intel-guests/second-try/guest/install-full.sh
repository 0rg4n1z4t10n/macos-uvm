#!/bin/sh
# Runs in the recovery, from the first MB of a disk that run.sh's full_base makes: puts all of macOS on a new disk, from the files of Apple's package of it, which
# is what Apple's installer would do. The changes: HFS+ and one volume where Apple has two on APFS from 10.15 on, "set-up done", and our agent as a service.
part() { /bin/dd if=/s of="$2" bs=1048576 skip="$1" ${3:+count=$3} 2> /dev/null; }
trap 'echo UVM-BASE failed; /sbin/reboot -q' EXIT
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
set -ex
for d in 0 1 2 3 4 5 6; do
  [ -e /dev/rdisk$d ] || continue
  case $(dd if=/dev/rdisk$d bs=512 count=1 2> /dev/null | head -c 9) in 070707*) files=$d ;; UVM-BLANK) new=$d ;; esac
done
/sbin/newfs_hfs -J -v 'Macintosh HD' /dev/rdisk${new}s1
mkdir /full; mount -t hfs /dev/disk${new}s1 /full
dd if=/dev/rdisk$files bs=1048576 2> /dev/null | ditto -x - /full || echo "ditto: $?"
[ -x /full/usr/libexec/xpcproxy ] && [ -d /full/System/Library/CoreServices/Finder.app ]
echo "UVM-FULL files are there"; df -m /full
data=/full/System/Library/Templates/Data; [ ! -d $data ] || ditto $data /full || echo "ditto: $?"
cd /full
mkdir -p Volumes dev cores Network Users/Shared usr/local/uvm Library/LaunchDaemons private/etc private/tmp private/var/tmp private/var/db/dyld System/Library/Receipts
chmod 1777 private/tmp private/var/tmp Users/Shared
for f in etc tmp var; do [ -e $f ] || [ -L $f ] || ln -s private/$f $f; done
touch private/var/db/.AppleSetupDone
part 1 usr/local/uvm/uvm-init 1; part 2 usr/local/uvm/uvm-hand 1; chmod 755 usr/local/uvm/uvm-*
part 3 System/Library/Receipts/com.apple.pkg.Core.bom
head -c 20000 /s | sed -n '/^<?xml/,/^<\/plist>/p' > Library/LaunchDaemons/com.github.uvm.agent.plist
chown 0:0 Library/LaunchDaemons/com.github.uvm.agent.plist; chmod 644 Library/LaunchDaemons/com.github.uvm.agent.plist
ls -l . private/etc/passwd private/var/db/dslocal/nodes/Default/users | head -40
mount -t devfs devfs /full/dev
chroot /full /usr/bin/update_dyld_shared_cache -force 2>&1 | grep -v 'weak-import\|not in .bom' | cut -c1-200 | tail -20
chroot /full /usr/sbin/kextcache -system-caches || echo "kextcache: $?"
ls -l /full/private/var/db/dyld
cd /; umount -f /full/dev; df -m /full; umount /full
sync
echo UVM-BASE made
trap - EXIT
reboot -q
exit
: << 'END'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>com.github.uvm.agent</string>
	<key>ProgramArguments</key>
	<array>
		<string>/usr/local/uvm/uvm-init</string>
		<string>agent</string>
		<string>--no-vsock</string>
		<string>--mux</string>
		<string>disk</string>
	</array>
	<key>StandardErrorPath</key>
	<string>/dev/console</string>
	<key>RunAtLoad</key>
	<true/>
</dict>
</plist>
END
