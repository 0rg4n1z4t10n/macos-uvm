R=/System/Volumes/FieldService D=/System/Volumes/Data U=/System/Volumes/FieldService/usr/local/uvm V=/System/Volumes
export PATH=$R/bin:$R/sbin:$R/usr/bin
exec > /dev/console 2>&1
$U/uvm-bind /usr $V/BaseSystem /sbin $V/FieldServiceRepair /System/Library $V/FieldServiceDiagnostic
O=$V/BaseSystem/d/usr
umount $D /Volumes
d=$(mount | sed -n 's#^/dev/disk\([0-9]*\)s[0-9]* on / .*#\1#p')
mount_apfs -o ro,nobrowse /dev/disk${d}s2 $D
$U/uvm-bind $D/Library $V/Hardware $D/private $V/iSCPreboot
mount_tmpfs -s 32m /Volumes
PLACES="/Users /private /Library /Applications /usr/local /opt /sbin /usr/libexec /usr/sbin /System/Library/LaunchDaemons /System/Library/LaunchAgents /System/Library/xpc"
apfs=$R/System/Library/Filesystems/apfs.fs/Contents/Resources
for d in /dev/disk[1-9]*s1; do
	case $($apfs/apfs.util -p ${d#/dev/} 2>/dev/null) in UVMPlaces)
		n=0; for p in $PLACES; do n=$((n + 1)); $apfs/mount_apfs -o nobrowse ${d%1}$n $p & done; wait
		mount_tmpfs /private/var/run; chmod 775 /private/var/run
		mount_tmpfs /System/Library/Audio/Plug-Ins/HAL/BTAudioHALPlugin.driver
		A=/System/Library/PrivateFrameworks/MobileAccessoryUpdater.framework/Versions/A/Support; [ -d $A ] || A=/System/Library/PrivateFrameworks/MobileAccessoryUpdater.framework/Support
		mount_tmpfs $A; ln -s $V/FieldServiceDiagnostic/d/Library/${A#/System/Library/}/* $A/; rm $A/auearlyboot; ln -s /usr/bin/true $A/auearlyboot
		exit 0 ;;
	esac
done
for n in private Library Users Applications usr/local opt; do mount_tmpfs /$n || echo "UVM folders: $n"; done
if [ -e $U/system/session ]; then for d in /dev/disk[1-9]*s1; do
	case $($R/System/Library/Filesystems/apfs.fs/Contents/Resources/apfs.util -p ${d#/dev/} 2>/dev/null) in UVMHome) umount /Users; mount_apfs $d /Users; break ;; esac
done; fi
ln -s $U /usr/local/uvm
never() { rm $1; printf '#!/bin/sh\nexit 0\n' > $1; chmod 755 $1; }
relinked() { local l; l=$(find $1 -maxdepth 1 -type l) && [ -n "$l" ] && cp -RPf $l $2/; }
keep_job() { rm $1; printf '#!/bin/sh\n[ "$XPC_SERVICE_NAME" = %s ] && exec %s\nexit 0\n' $2 $3 > $1; chmod 755 $1; }
mount_tmpfs /sbin; ln -s $V/FieldServiceRepair/d/sbin/* /sbin/; relinked $V/FieldServiceRepair/d/sbin /sbin
rm /sbin/launchd /sbin/mount; cp $V/FieldServiceRepair/d/sbin/launchd /sbin/launchd
ln -s $V/FieldServiceRepair/d/sbin/mount /sbin/mount.apple
printf '#!/bin/sh\n[ "$1" = -P ] && exit 0\nexec /sbin/mount.apple "$@"\n' > /sbin/mount; chmod 755 /sbin/mount
for d in libexec sbin; do mount_tmpfs /usr/$d; ln -s $O/$d/* /usr/$d/; relinked $O/$d /usr/$d; done
for n in libexec/init_data_protection sbin/BootCacheControl libexec/cc_fips_test libexec/aidearlyboot; do [ -e $O/$n ] && never /usr/$n; done
keep_job /usr/libexec/applekeystored com.apple.applekeystored $O/libexec/applekeystored; never /sbin/fsck; never /usr/libexec/tzinit; never /usr/libexec/init_exclavekit
rm /usr/libexec/init_featureflags; cp $R/usr/libexec/init_featureflags /usr/libexec/; ln -s $O/libexec/init_featureflags /usr/libexec/init_featureflags.apple
A=PrivateFrameworks/MobileAccessoryUpdater.framework/Versions/A/Support; [ -d /System/Library/$A ] || A=PrivateFrameworks/MobileAccessoryUpdater.framework/Support
mount_tmpfs /System/Library/$A; ln -s $V/FieldServiceDiagnostic/d/Library/$A/* /System/Library/$A/; never /System/Library/$A/auearlyboot
A=/System/Library/Audio/Plug-Ins/HAL/BTAudioHALPlugin.driver; [ -d $A ] && mount_tmpfs $A
$R/usr/libexec/rc.temporaryDataVolume
cd /Library; put=() old=()
for x in $V/Hardware/d/Library/*; do
	n=${x##*/}
	case $n in Preferences | Caches | Logs | Keychains | "Application Support" | Updates | Receipts | InstallerSandboxes | Launch* | Security | SystemMigration | Staged* | *Collections | System*Extensions) continue ;; esac
	for y in "$x"/*; do [ -e "$y" ] && put+=("$x") && [ -d "$n" ] && old+=("$n"); break; done
done
rm -r "${old[@]}"; ln -s "${put[@]}" .; cd /
rm -r /private/var/db/dslocal; cp -Rp $V/iSCPreboot/d/private/var/db/dslocal /private/var/db/
[ -e $U/system/kept.tar ] && tar xpf $U/system/kept.tar -C /
mkdir -p /private/var/db/timezone; ln -s /usr/share/zoneinfo.default /private/var/db/timezone/zoneinfo
W="LaunchDaemons LaunchAgents"; [ -e $U/system/session ] && W=LaunchDaemons
for n in $W; do
	mount_tmpfs /System/Library/$n; cp -R $R/System/Library/$n/ /System/Library/$n/
	[ -d $U/system/$n ] && cp -R $U/system/$n/ /System/Library/$n/
done
cp $V/FieldServiceDiagnostic/d/Library/LaunchDaemons/com.apple.opendirectoryd.plist /System/Library/LaunchDaemons/
if [ -e $U/system/session ]; then
	cd $V/FieldServiceDiagnostic/d/Library/LaunchDaemons; rm -f $(ls ../LaunchAgents | sed 's#^#/System/Library/LaunchDaemons/#'); cp $(ls ../LaunchAgents | while read x; do [ -e $x ] && echo $x; done) /System/Library/LaunchDaemons/; cd /
fi
[ -e $U/system/session ] && { mount_tmpfs /System/Library/LaunchAgents; ln -s $V/FieldServiceDiagnostic/d/Library/LaunchAgents/* /System/Library/LaunchAgents/; }
(cd /System/Library/LaunchDaemons; rm -f $(sed 's/$/.plist/' $U/system/off.txt); cd ../LaunchAgents; [ -e $U/system/session ] && rm -f $(sed '/MenuBarAgent/d; s/$/.plist/' $U/system/off.txt))
if [ -e $U/system/session ]; then
	cp $U/system/tester.plist /private/var/db/dslocal/nodes/Default/users/; chmod 600 /private/var/db/dslocal/nodes/Default/users/tester.plist
	mkdir -p /private/var/db/com.apple.xpc.launchd; T="/System/Library/User Template"
	[ -d /Users/tester ] || { cp -R "$T/Non_localized" /Users/tester; cp -R "$T/English.lproj/" /Users/tester/; cp $U/system/user.plist /Users/tester/Library/Preferences/.GlobalPreferences.plist
	mkdir -p /Users/tester/Library/Caches; chmod 700 /Users/tester/Library; /usr/sbin/chown -R 501:20 /Users/tester; }
	(echo '<plist version="1.0"><dict>'; sed '/MenuBarAgent/d; s#.*#<key>&</key><true/>#' $U/system/off.txt; echo '</dict></plist>') > /private/var/db/com.apple.xpc.launchd/disabled.501.plist
fi
L=/System/Library/xpc
mount_tmpfs $L; ln -s $V/FieldServiceDiagnostic/d/Library/xpc/* $L/; rm $L/launchd.plist
if [ -e $U/system/launchd.plist ]; then cp $U/system/launchd.plist $L/; else cp $R$L/launchd.plist $L/; fi
if [ -e $U/system/bake ]; then
	for d in 0 1 2 3 4 5 6 7 8 9; do [ -e /dev/rdisk$d ] && [ -z "$(dd if=/dev/rdisk$d bs=65536 count=16 2>/dev/null | LC_ALL=C tr -d '\0' | head -c 1)" ] && break; done
	ls /dev/disk* > /private/tmp/before
	$apfs/newfs_apfs -v UVMPlaces /dev/disk$d; sleep 0.5; c=$(ls /dev/disk* | comm -13 /private/tmp/before - | grep 's1$'); c=${c%s1}; rm /private/tmp/before
	n=0; at=/Volumes/bake; mkdir $at
	for p in $PLACES; do
		n=$((n + 1)); [ $n = 1 ] || $apfs/newfs_apfs -A -v "UVMPlace$n" $c
		$apfs/mount_apfs ${c}s$n $at; (cd $p; tar cpf - . ) | tar xpf - -C $at; chown $(stat -f %u:%g $p) $at; chmod $(stat -f %Lp $p) $at; umount $at
	done
	sync; echo "baked $c $n" > /private/tmp/baked
fi
exit 0
