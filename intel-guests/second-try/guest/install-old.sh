#!/bin/sh
# Runs in a recovery of 10.7 to 10.12, from the first MB of the disk that run.sh's old_full_base makes. Leaves two files for the next start: a hook of Apple's
# /etc/rc.install, which has Apple's own installer put all of the system on a new disk, and desktop.sh, which goes there.
part() { /bin/dd if=/s of="$2" bs=1048576 skip="$1" count=1 2> /dev/null; /bin/chmod 755 "$2"; }
trap 'echo UVM-BASE failed; /sbin/reboot -q' EXIT
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
set -ex
part 1 /etc/desktop.sh
cat > /etc/rc.cdrom.preWS << 'END'
#!/bin/sh
exec > /dev/console 2>&1
export PATH=/usr/bin:/bin:/usr/sbin:/sbin COMMAND_LINE_INSTALL=1
sw_vers
for d in 0 1 2 3 4 5 6; do
  [ -e /dev/rdisk$d ] && [ "$(dd if=/dev/rdisk$d bs=512 count=1 2> /dev/null | head -c 9)" = UVM-BLANK ] && new=$d
done
newfs_hfs -J -v 'Macintosh HD' /dev/rdisk${new}s1
full='/Volumes/Macintosh HD'
diskutil mount disk${new}s1 || { mkdir "$full"; mount -t hfs /dev/disk${new}s1 "$full"; }
i=0; until set -- /Volumes/*/Packages/OSInstall.mpkg; [ -e "$1" ]; do i=$((i + 1)); [ $i -lt 60 ] || break; sleep 1; done
mount; ls -l "$1"
now=$(date +%m%d%H%M%Y); date 100100002013
echo "UVM-INSTALL begins"
installer -verboseR -allowUntrusted -pkg "$1" -target "$full" 2>&1 | awk '{ line = $0; sub(/[0-9.]+$/, "", line); if (line != last || ++n % 40 == 0) print; last = line; fflush() }'
date "$now"
tail -40 /var/log/install.log | cut -c1-300
cd "$full" && ls && [ -d System/Library/CoreServices/Finder.app ] || { echo UVM-BASE failed; reboot -q; }
mkdir -p usr/local/uvm Library/LaunchDaemons Library/LaunchAgents
cp /etc/desktop.sh usr/local/uvm/desktop.sh; chmod 755 usr/local/uvm/desktop.sh
touch private/var/db/.AppleSetupDone
# As in old-terminal.sh: two drivers that the window server would wait for, and one that 10.8 stops at.
e=System/Library/Extensions
# 10.7's drivers for the processor's power states use MONITOR without asking.
power=; case $(sw_vers -productVersion) in 10.7*) power="$e/AppleIntelCPUPowerManagement.kext $e/AppleIntelCPUPowerManagementClient.kext" ;; esac
for f in $e/IOBluetoothFamily.kext $e/IOPlatformPluginFamily.kext/Contents/PlugIns/ACPI_SMC_PlatformPlugin.kext $e/AppleGraphicsControl.kext/Contents/PlugIns/ApplePolicyControl.kext $power; do
  [ ! -e $f ] || sed -i.apple -e 's/<key>IOKitPersonalities</<key>XOKitPersonalities</' $f/Contents/Info.plist
done
touch $e
job() { # FOLDER NAME COMMAND...
  { echo '<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict>'
    echo "<key>Label</key><string>com.github.uvm.$2</string><key>RunAtLoad</key><true/><key>ProgramArguments</key><array>"
    folder=$1 name=$2; shift 2; for a; do echo "<string>$a</string>"; done; echo '</array></dict></plist>'; } > "Library/$folder/com.github.uvm.$name.plist"
  chown 0:0 "Library/$folder/com.github.uvm.$name.plist"; chmod 644 "Library/$folder/com.github.uvm.$name.plist"
}
job LaunchDaemons desktop /bin/sh /usr/local/uvm/desktop.sh
job LaunchAgents terminal /usr/bin/open -a Terminal
kernel() { ls -l System/Library/Caches/com.apple.kext.caches/Startup/kernelcache System/Library/PrelinkedKernels/prelinkedkernel 2> /dev/null; }
kernel | grep -q . || { mount -t devfs devfs dev; chroot . /usr/sbin/kextcache -system-prelinked-kernel || chroot . /usr/sbin/kextcache -system-caches; umount dev; }
kernel; df -m .
cd /; sync; umount "$full" || umount -f "$full"
echo UVM-BASE made
reboot -q
END
chmod 755 /etc/rc.cdrom.preWS
rm /s
sync
echo UVM-BASE made
trap - EXIT
mount -ur / || true
reboot -q
exit
