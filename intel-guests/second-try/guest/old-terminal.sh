#!/bin/sh
# Runs in a recovery of 10.7 to 10.12, from the first MB of the disk that run.sh's old-terminal makes. Apple's /etc/rc.install calls /etc/rc.cdrom.postWS, if
# there is one, right after the window server's start and before its language window: ours is Terminal, and stays, so nothing of the installer starts.
trap 'echo UVM-BASE failed; /sbin/reboot -q' EXIT
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
set -ex
# Reading the libraries ahead, for a DVD's sake; and 10.12's progress bar, which lies over all until the language window ends it.
[ ! -e /System/Installation/CDIS/preheat.sh ] || chmod -x /System/Installation/CDIS/preheat.sh
for f in /System/Library/LaunchDaemons/com.apple.InstallerProgress.plist /System/Library/LaunchAgents/com.apple.InstallerProgress.la.plist; do [ ! -e $f ] || mv $f /var/root/; done
# /etc/rc.cdrom puts 16 small memory disks over the folders that programs write to, 3.4 s on 10.12's way to its windows: the disk itself can be written here.
sed -i '' -e 's|^mount -u -o ro /$|mount -uw /; rm -rf /private/var/run/* /private/tmp/* /private/var/tmp/*|' -e '/^RAMDisk()/{n;s/{/{ return 0/;}' /etc/rc.cdrom
grep -c '^{ return 0\|^mount -uw' /etc/rc.cdrom || true
# The drivers that the window server would wait for, and one that 10.8 stops at: run.sh takes them out of the kernel file, this keeps the loader of drivers
# from starting them.
e=/System/Library/Extensions
for f in $e/IOBluetoothFamily.kext $e/IOPlatformPluginFamily.kext/Contents/PlugIns/ACPI_SMC_PlatformPlugin.kext $e/AppleGraphicsControl.kext/Contents/PlugIns/ApplePolicyControl.kext; do
  [ ! -e $f ] || sed -i '' 's/<key>IOKitPersonalities</<key>XOKitPersonalities</' $f/Contents/Info.plist
done
touch $e
cat > /etc/rc.cdrom.postWS << 'END'
#!/bin/sh
echo UVM-WINDOWS can come > /dev/console
(for t in 2 2 4 5 6; do sleep $t; echo UVM-BUSY; ioreg -w 0 | grep -E 'busy [1-9]' | cut -c1-150 | head -12; done) > /dev/console 2>&1 &
export __OSINSTALL_ENVIRONMENT=1 CI_DEFAULT_OPENCL_USAGE=0 HOME=/var/root
exec /Applications/Utilities/Terminal.app/Contents/MacOS/Terminal > /dev/console 2>&1
END
chmod 755 /etc/rc.cdrom.postWS
cat > /var/root/.bash_profile << 'END'
echo UVM-SHELL in Terminal > /dev/console
sw_vers; ls /
[ -e /var/tmp/uvm-end ] || { touch /var/tmp/uvm-end; (sleep 15; ps -axo pid,time,comm | sort -k2 -r | head -40; df -k; echo UVM-END; sync; reboot -q) > /dev/console 2>&1 & }
END
cp /var/root/.bash_profile /var/root/.profile
rm /s
sync
echo UVM-BASE made
trap - EXIT
mount -ur / || true
reboot -q
exit
