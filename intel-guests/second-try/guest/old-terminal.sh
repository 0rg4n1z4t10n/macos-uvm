#!/bin/sh
# Runs in a recovery of 10.7 to 10.12, from the first MB of the disk that run.sh's old-terminal makes. Apple's /etc/rc.install calls /etc/rc.cdrom.postWS, if
# there is one, right after the window server's start and before its language window: ours is Terminal, and stays, so nothing of the installer starts.
trap 'echo UVM-BASE failed; /sbin/reboot -q' EXIT
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
set -ex
# Reading the libraries ahead, for a DVD's sake; and 10.12's progress bar, which lies over all until the language window ends it.
[ ! -e /System/Installation/CDIS/preheat.sh ] || chmod -x /System/Installation/CDIS/preheat.sh
for f in /System/Library/LaunchDaemons/com.apple.InstallerProgress.plist /System/Library/LaunchAgents/com.apple.InstallerProgress.la.plist; do [ ! -e $f ] || mv $f /var/root/; done
# /etc/rc.cdrom puts 12 to 16 small memory disks over the folders that programs write to, 3.4 s on 10.12's way to its windows. One does as well.
dd if=/s of=/v bs=1048576 skip=1 count=1 2> /dev/null
. /v
rm /v
sed -i '' '/^RAMDisk()/,/^}/{
/^}/a\
. /etc/uvm-var.sh
}' /etc/rc.cdrom
grep -n 'uvm-var\|^mount\|RAMDisk /' /etc/rc.cdrom
# The drivers that the window server would wait for, and one that 10.8 stops at: run.sh takes them out of the kernel file, this keeps the loader of drivers
# from starting them.
e=/System/Library/Extensions
# 10.7's drivers for the processor's power states use MONITOR without asking.
power=; case $(sw_vers -productVersion) in 10.7*) power="$e/AppleIntelCPUPowerManagement.kext $e/AppleIntelCPUPowerManagementClient.kext" ;; esac
for f in $e/IOBluetoothFamily.kext $e/IOPlatformPluginFamily.kext/Contents/PlugIns/ACPI_SMC_PlatformPlugin.kext $e/AppleGraphicsControl.kext/Contents/PlugIns/ApplePolicyControl.kext $power; do
  [ ! -e $f ] || sed -i '' 's/<key>IOKitPersonalities</<key>XOKitPersonalities</' $f/Contents/Info.plist
done
touch $e
# Apple's sound server sleeps up to 2 s at its start for a sound device to come, and Terminal, as each program that has a sound, waits for it before its first
# window. The VM has no sound device. Without the server Terminal asks again for 5 s, so uvm-no-sound answers in its place.
dd if=/s bs=1048576 skip=5 count=1 of=/uvm-no-sound 2> /dev/null
f=/System/Library/LaunchDaemons/com.apple.audio.coreaudiod.plist
if [ -e $f ] && [ -n "$(head -c 4 /uvm-no-sound | tr -d '\000')" ]; then
  chmod 755 /uvm-no-sound
  mv $f /var/root/
  cat > $f << 'END'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>Label</key><string>com.apple.audio.coreaudiod</string><key>ProgramArguments</key><array><string>/uvm-no-sound</string></array>
<key>MachServices</key><dict><key>com.apple.audio.coreaudiod</key><true/><key>com.apple.audio.audiohald</key><true/></dict></dict></plist>
END
fi
# The window server shows nothing in its first 3 s, unless the program that Apple starts first tells it to begin.
dd if=/s bs=1048576 skip=6 count=1 of=/uvm-show 2> /dev/null
chmod 755 /uvm-show
cat > /etc/rc.cdrom.postWS << 'END'
#!/bin/sh
echo UVM-WINDOWS can come > /dev/console
/uvm-show &
[ ! -x /uvm-stacks ] || { /uvm-stacks WindowServer 14 400 & /uvm-stacks opendirectoryd 45 200 & for u in 0 88 501; do /uvm-stacks -stat $u /Library/Frameworks 200 20 & done; }
(which ioreg; for t in 1 1 1 1 2 6; do sleep $t; echo UVM-BUSY; ioreg -w 0 | grep -E 'busy [1-9]' | cut -c1-150 | head -12; done) > /dev/console 2>&1 &
export __OSINSTALL_ENVIRONMENT=1 CI_DEFAULT_OPENCL_USAGE=0 HOME=/var/root
# Apple's /etc/rc.install makes a keychain for root, after the place where it calls this, from 10.14 on also one for the system. The programs of a recovery
# run in the session of the system, where only the second counts: without it Safari of 10.10 to 10.13 stops at a question.
(sed -n '/^# Add and unlock a .*keychain/,/^$/p' /etc/rc.install | sh; k=/Library/Keychains/System.keychain
[ -e $k ] || { /usr/bin/security create-keychain -p '' $k; /usr/bin/security unlock-keychain -p '' $k; }; touch /private/var/tmp/uvm-keychain) > /dev/null 2>&1 &
# Only for a test (../../tests): a disk with orders for this start.
for d in 1 2 3 4 5 6 0; do
  [ "$(dd if=/dev/disk$d bs=512 count=1 2> /dev/null | head -c 12)" = '#UVM-ORDERS ' ] || continue
  dd if=/dev/disk$d bs=1048576 count=1 2> /dev/null | tr -d '\000' > /var/tmp/orders
  sh /var/tmp/orders $d; reboot -q; exit
done
# 10.11's Terminal writes 68 KB about fonts that a recovery lacks, and a serial line takes half a second for that.
exec /Applications/Utilities/Terminal.app/Contents/MacOS/Terminal > /dev/null 2>&1
END
chmod 755 /etc/rc.cdrom.postWS
# Only for a look: what Terminal and the window server wait for.
dd if=/s bs=1048576 skip=4 count=1 of=/uvm-stacks 2> /dev/null
[ -n "$(head -c 4 /uvm-stacks | tr -d '\000')" ] && chmod 755 /uvm-stacks || rm -f /uvm-stacks
cat > /var/root/.bash_profile << 'END'
echo UVM-SHELL in Terminal > /dev/console
sw_vers; ls /
# What the first start has worked out, as the list of all fonts, waits for the next ones in the copy that they begin with. From 10.11 on the font service keeps none if
# the system's disk can't be written, but takes a finished one that lies beside it: here it makes one, for a second Terminal, while the disk can be.
[ -e /var/tmp/uvm-end ] || { touch /var/tmp/uvm-end; (sleep 15; mount; ps -axo pid,time,comm | sort -k2 -r | head -40; df -k; . /etc/uvm-kept.sh; echo UVM-END; sync; reboot -q) > /dev/console 2>&1 & }
END
cat > /etc/uvm-kept.sh << 'END'
kept=/private/var.copy/uvm-kept r=/System/Library/Frameworks/ApplicationServices.framework/Versions/A/Frameworks/ATS.framework/Versions/A/Resources/ReadOnlyDB
fonts() { find /private/var/folders /private/tmp -name fontregistry.user 2> /dev/null | tail -1; }
service() { for p in $(ps -axo pid,comm | sed -n 's|^ *\([0-9]*\) .*/fontd$|\1|p'); do kill $p; done; }
if [ ! -e $kept ] && mount -uw /; then
  # Only whole: with a journal beside it that still counts, the next start would undo the half list and begin anew.
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    f=$(fonts)
    [ -n "$f" ] || break
    ls -l "${f%/*}"
    [ -n "$(head -c 8 "$f-journal" 2> /dev/null | tr -d '\000')" ] || break
    sleep 1
  done
  if [ -z "$(fonts)" ]; then
    service
    /Applications/Utilities/Terminal.app/Contents/MacOS/Terminal &
    sleep 15
    service
    sleep 1
    f=$(fonts)
    if [ -s "$f" ]; then
      ls -l "${f%/*}"
      mkdir -p $r
      for x in "${f%/*}"/*.user*; do n=${x##*/}; cp -p "$x" "$r/${n/.user/.readonly}"; done
      # Its journal is empty now, and one that lies beside it couldn't be written.
      [ -s $r/fontregistry.readonly-wal ] || { rm -f $r/*-wal $r/*-shm; printf '\001\001' | dd of=$r/fontregistry.readonly bs=1 seek=18 conv=notrunc 2> /dev/null; }
      chmod -R a+rX $r
      ls -l $r
    fi
  fi
  find /private/var/folders -type f | head -30
  service
  sleep 1
  f=$(fonts)
  [ -z "$f" ] || ls -l "${f%/*}"
  rm -rf /private/var.copy/folders
  cp -pR /private/var/folders /private/var.copy/folders && : > $kept
  # A kernel file with the drivers that are loaded by now, for run.sh's disk with the kernel on it: the loader of drivers has nothing left to do then.
  for d in 0 1 2 3 4 5 6; do
    [ "$(dd if=/dev/rdisk$d bs=512 count=1 2> /dev/null | head -c 10)" = UVM-KERNEL ] || continue
    n=$(dd if=/dev/rdisk$d bs=512 count=1 2> /dev/null | tr -s ' ' '\n' | sed -n 2p)
    dd if=/dev/rdisk$d bs=1048576 skip=1 count=$((n / 1048576 + 1)) 2> /dev/null | head -c $n > /kernel.uvm
    _com_apple_kextd_skiplocks=1 /usr/sbin/kextcache -v 2 -arch x86_64 -all-loaded -no-authentication -kernel /kernel.uvm -prelinked-kernel /linked.uvm /System/Library/Extensions 2>&1 | grep -v 'not demanded\|skipping' | head -20
    ls -l /kernel.uvm /linked.uvm
    dd if=/linked.uvm of=/dev/rdisk$d bs=1048576 seek=32 conv=sync 2> /dev/null && echo UVM-KERNEL made
    rm -f /kernel.uvm /linked.uvm
    break
  done
fi
END
cp /var/root/.bash_profile /var/root/.profile
# With a list of programs behind this script: a cache of the libraries that they use, as a full macOS has one and recoveries don't.
paths=/private/var/db/dyld/shared_region_roots/uvm.paths
mkdir -p ${paths%/*}
dd if=/s bs=1048576 skip=2 count=1 2> /dev/null | tr -d '\000' > $paths
if [ -s $paths ]; then
  echo "UVM-CACHE of the libraries of $(wc -l < $paths) programs"
  # 10.12's tool leaves out each library that names a missing one, also one that it may do without: uvm-stubs puts empty ones there.
  dd if=/s bs=1048576 skip=3 count=1 of=/uvm-stubs 2> /dev/null
  [ -z "$(head -c 4 /uvm-stubs | tr -d '\000')" ] || { chmod +x /uvm-stubs; /uvm-stubs / /usr/lib /System/Library; }
  # The tool gives up at a library whose pointers are scrambled on purpose, as 10.11's and 10.12's CoreADI: such a one stays outside the cache. It finds libraries by the names in
  # them, so another name in the same folder doesn't hide one. In 10.12 Security needs CoreADI, and nearly everything Security, so there a copy that
  # the tool can take stands in while it works. The loader sees by the date that the library on the disk is another one and takes that.
  # One that wants something that isn't there, or needs a library that was left out, stays outside altogether.
  aside= try=0
  while [ $try -lt 60 ]; do
    try=$((try + 1)) copy=yes
    ! update_dyld_shared_cache -force -arch x86_64 > /var/root/cache.txt 2>&1 || break
    refused=$(sed -n 's|.* in \(/[^ ]*\)$|\1|p' /var/root/cache.txt | tail -1)
    [ -n "$refused" ] || { copy=; refused=$(sed -n -e 's|.* used in: \(/[^ ]*\).*|\1|p' -e "s|.* needed by '\([^']*\)'.*|\1|p" /var/root/cache.txt | tail -1); }
    echo "update_dyld_shared_cache: stops at $refused, $(grep failed: /var/root/cache.txt | tail -1 | sed 's|.*failed: ||' | cut -c1-400)"
    # The tool itself needs these.
    case ${copy:-$refused} in */Security | */DiskArbitration | */CoreFoundation | */Foundation | */IOKit | /usr/lib/*) break ;; esac
    [ -n "$refused" ] && [ -f "$refused" ] || break
    link=$(ls -l "$refused" | sed -n 's|.* -> ||p')
    case $link in */*) refused=$(cd "${refused%/*}" && cd "${link%/*}" && pwd -P)/${link##*/} ;; ?*) refused=${refused%/*}/$link ;; esac
    mkdir -p "/private/var/root/aside${refused%/*}"
    mv "$refused" "/private/var/root/aside$refused"
    [ -z "$copy" ] || [ ! -x /uvm-stubs ] || /uvm-stubs -still "/private/var/root/aside$refused" "$refused" || rm -f "$refused"
    aside="$aside $refused"
  done
  for f in $aside; do mv -f "/private/var/root/aside$f" "$f"; done
  rm -rf /private/var/root/aside /uvm-stubs
  grep -v "can't use root" /var/root/cache.txt | cut -c1-200 | tail -40 || true
  grep -E '/(Security|CoreADI)\.framework' /var/root/cache.txt | cut -c1-400 | head -8 || true
  [ -s /private/var/db/dyld/dyld_shared_cache_x86_64 ]
  grep -c '^/' /private/var/db/dyld/dyld_shared_cache_x86_64.map || true
fi
rm -f $paths
# The loader of drivers checks the signature of each driver that isn't in the kernel file, and asks the network whether the signer's certificate has been called back:
# 1.5 s in 10.11, for a VM that has no network this early. These are the settings of Apple's Keychain Access for not asking.
mkdir -p /var/root/Library/Preferences
for d in /Library/Preferences /var/root/Library/Preferences; do
  cat > $d/com.apple.security.revocation.plist << 'END'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CRLStyle</key><string>None</string><key>OCSPStyle</key><string>None</string></dict></plist>
END
done
pack_var
ls -l /private/dyld
df -m /
rm /s
sync
echo UVM-BASE made
trap - EXIT
mount -ur / || true
reboot -q
exit
