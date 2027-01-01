# What full.m has done in the VM. V (version), B (build), G (volume group), SNAP and N (the VM's number) are set before this text, and the name of one function follows it.
# Every function ends with "DONE NAME", or with "FAIL" and why.
cd /private/tmp || exit 1
R=/Volumes/ramdisk A=/System/Library/Filesystems/apfs.fs/Contents/Resources
on() { mount | sed -n "s#^/dev/\(disk[0-9s]*\) on $1 (.*#\1#p" | head -1; } # the volume at a folder
with() { diskutil apfs list ${2:+"$2"} | grep "($1)" | sed -E 's/.*: *(disk[0-9]+s[0-9]+).*/\1/' | head -1; } # role, container
uuid() { diskutil info "$1" | awk '/Volume UUID/ { print $NF }'; }
fail() { echo "FAIL $*"; exit 1; }

seal() {
  for _ in $(seq 50); do
    for v in /Volumes/*; do [ ! -L "$v" ] && [ "$(plutil -extract ProductVersion raw "$v/System/Library/CoreServices/SystemVersion.plist" 2> /dev/null)" = "$V" ] && [ -d "$v/System/Library/Templates/Data" ] && AT=$v; done
    for v in /Volumes/*; do [ -x "$v/usr/sbin/mtree" ] && [ ! -d "$v/System/Library/Templates/Data" ] && R=$v; done # the RAM disk's name differs between versions
    [ -n "$AT" ] && [ -x $R/usr/sbin/mtree ] && break; sleep 0.3
  done
  [ -n "$AT" ] || fail "no volume with $V: $(ls /Volumes | tr '\n' ' ')"
  [ -x $R/usr/sbin/mtree ] || fail "no tools: $(ls /Volumes | tr '\n' ' ')"; [ -x $A/apfs_sealvolume ] || A=$R$A
  S=$(on "$AT"); C=$(echo "$S" | sed -E 's/^(disk[0-9]+)s.*/\1/'); S=$(echo "$S" | sed -E 's/^(disk[0-9]+s[0-9]+).*/\1/'); [ -n "$S" ] || fail "no name for $AT"
  $R/usr/sbin/mtree -p "$AT" -m /private/tmp/remap.xml -f mtree.txt > /dev/null 2>&1; echo "list $?"; [ -s remap.xml ] || fail "mtree wrote no second list"
  diskutil unmount force "$S"; diskutil apfs resizeContainer "$C" 0 2>&1 | tail -1
  $A/apfs_sealvolume -R /private/tmp/remap.xml -I root_hash.im4p -P -s "$SNAP" "/dev/$S" > seal.txt 2>&1; code=$?
  tr '\r' '\n' < seal.txt | grep -v "hash records" | tail -5 | cut -c1-200; [ $code = 0 ] || fail "Apple's hash of the system volume doesn't fit: $code"
  diskutil apfs addVolume "$C" APFS Data -role D -groupWith "$S" -nomount 2>&1 | tail -1
  for p in Preboot:B Recovery:R VM:V; do diskutil apfs addVolume "$C" APFS "${p%:*}" -role "${p#*:}" -nomount 2>&1 | tail -1; done
  D=$(with Data "$C") P=$(with Preboot "$C"); [ -n "$D" ] && [ -n "$P" ] || fail "volumes"
  mkdir -p d sy; mount_apfs "/dev/$D" d || fail "Data"; mount_apfs -o rdonly "/dev/$S" sy || fail "the sealed volume can't be opened"
  ditto sy/System/Library/Templates/Data d || fail "ditto"
  echo "UUID system $(uuid "$S")"; echo "UUID data $(uuid "$D")"; echo "UUID preboot $(uuid "$P")"; sync; umount d sy; echo "DONE seal"
}

libraries() { # SIZES of the two images, in bytes, tell which disk is which
  P=$(with Preboot) S=$(with System); [ -n "$P" ] && [ -n "$S" ] || fail "no Preboot"
  mkdir -p p; mount_apfs "/dev/$P" p || fail "Preboot"; c=p/$G/cryptex1/current
  mkdir -p "$c" "p/$G/boot" "p/$(uuid "$S")" p/Cryptexes/OS p/Cryptexes/App p/Cryptexes/Incoming/OS
  for w in $SIZES; do
    found=
    for k in /dev/disk?; do
      [ "$(diskutil info "$k" 2> /dev/null | sed -nE 's/.*\(([0-9]+) Bytes.*/\1/p' | head -1)" = "${w#*:}" ] || continue
      dd if="/dev/r${k#/dev/}" of="$c/${w%:*}.dmg" bs=4m 2>&1 | tail -1; found=1; break
    done
    [ -n "$found" ] || fail "no disk for ${w%:*}"
  done
  cp os.dmg.* app.dmg.* "$c/" && cp ticket.im4m "$c/apticket.vma2macosap.$N.im4m" && cp -c "$c/os.dmg" "$c/os.clone.dmg" || fail "copies"
  df -m p | tail -1; sync; umount p; echo "DONE libraries"
}

helper() {
  for d in /dev/disk?; do diskutil info "$d" 2> /dev/null | grep -q "(5242880000 Bytes)" && N=${d#/dev/}; done; [ -n "$N" ] || fail "no disk"
  diskutil partitionDisk "$N" GPT %Apple_APFS_ISC% %noformat% R 2>&1 | tail -1; P=$(diskutil list "$N" | awk '/ISC/ { print $NF }')
  W=newfs_apfs; if [ -n "$OLD" ]; then S=$(with System); mkdir -p s; [ -n "$S" ] && mount_apfs -o rdonly "/dev/$S" s || fail "the system, for its own tool"; W=s/sbin/newfs_apfs; fi
  "$W" -C "/dev/$P" || fail "container"; sleep 1; C=$(diskutil list "$N" | grep ISC | grep -oE "Container disk[0-9]+" | cut -d' ' -f2)
  newfs_apfs -A -v iSCPreboot -R b "$C" && newfs_apfs -A -v xarts "$C" && newfs_apfs -A -v Hardware -R h "$C" && newfs_apfs -A -v Recovery -R r "$C" || fail "volumes"; sync; echo "DONE helper"
}

agent() {
  D=$(with Data); [ -n "$D" ] || fail "no Data"
  diskutil unmount force "$D" > /dev/null 2>&1; mkdir -p d; mount_apfs "/dev/$D" d || fail "Data"
  A=d/Library/Apple/System/Library/LaunchDaemons # what lies in /Library/LaunchDaemons waits 1.6 to 2 s for the list of background items since macOS 13
  mkdir -p d/Library/uvm $A d/private/var/db; cp uvm-init uvm-window d/Library/uvm/ || fail "our programs"
  cat > d/Library/uvm/hands << 'H'
#!/bin/sh
until pgrep -x Dock > /dev/null && launchctl print gui/501 > /dev/null 2>&1; do sleep 0.3; done
exec launchctl asuser 501 /Library/uvm/uvm-window --hands
H
  chmod 755 d/Library/uvm/*; chown -R root:wheel d/Library/uvm
  if [ -s card.tar ]; then # the system itself stays as Apple sealed it. Programs take a card's driver from here only if it's protected like the system
    b=d/Library/GPUBundles; mkdir -p $b && tar -xf card.tar -C $b && chown -R root:wheel $b && xattr -w com.apple.rootless KernelExtensionManagement $b && chflags -R restricted $b || fail "the card's files"; ls -ldO $b $b/*
  fi
  cat > $A/dev.uvm.agent.plist << 'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>Label</key><string>dev.uvm.agent</string><key>ProgramArguments</key><array><string>/Library/uvm/uvm-init</string><string>agent</string></array><key>RunAtLoad</key><true/><key>KeepAlive</key><true/><key>ProcessType</key><string>Interactive</string><key>StandardErrorPath</key><string>/dev/console</string><key>StandardOutPath</key><string>/dev/console</string></dict></plist>
P
  chown root:wheel $A/dev.uvm.agent.plist; chmod 644 $A/dev.uvm.agent.plist; chflags restricted $A/dev.uvm.agent.plist; touch d/private/var/db/.AppleSetupDone; sync; umount d; echo "DONE agent"
}

# From here on in the full system itself. A test user who logs in alone, with a password that everybody may know: the VM's disk holds nothing else.
user() {
  case $V in
    11.*) # sysadminctl never ends there
      T="dscl . -create /Users/tester"; $T; $T UserShell /bin/zsh; $T RealName Tester; $T UniqueID 501; $T PrimaryGroupID 20; $T NFSHomeDirectory /Users/tester
      dscl . -append /Groups/admin GroupMembership tester; dscl . -passwd /Users/tester uvm-tester ;;
    *) sysadminctl -addUser tester -fullName Tester -password uvm-tester -admin 2>&1 | tail -2 | cut -c1-200 ;;
  esac
  [ -d /Users/tester ] || createhomedir -c -u tester 2>&1 | tail -1; id tester || fail "no user"
  P=/Users/tester/Library/Preferences; F=$P/com.apple.SetupAssistant.plist; mkdir -p $P; [ -s $F ] || plutil -create xml1 $F 2> /dev/null || echo '<plist version="1.0"><dict/></plist>' > $F
  for k in DidSeeCloudSetup DidSeeSiriSetup DidSeePrivacy DidSeeAppearanceSetup DidSeeScreenTime DidSeeTouchIDSetup DidSeeAccessibility DidSeeAppStore DidSeeActivationLock DidSeeTermsOfAddress DidSeeLockdownMode DidSeeIntelligence DidSeeSyncSetup \
           DidSeeSyncSetup2 DidSeeiCloudLoginForStorageServices DidSeeTrueTone SkipFirstLoginOptimization; do plutil -replace $k -bool true $F; done
  for k in LastSeenCloudProductVersion LastPreLoginTasksPerformedVersion LastSeenDiagnosticsProductVersion LastSeenSiriProductVersion LastSeenIntelligenceProductVersion; do plutil -replace $k -string "$V" $F; done
  for k in LastSeenBuddyBuildVersion LastPreLoginTasksPerformedBuild; do plutil -replace $k -string "$B" $F; done
  plutil -replace LastPrivacyBundleVersion -string 99 $F; plutil -replace MiniBuddyLaunch -bool false $F; chown -R tester:staff $P; chmod 600 $F
  perl -e '@k=(0x7d,0x89,0x52,0x23,0xd2,0xbc,0xdd,0xea,0xa3,0xb9,0x1f); $p="uvm-tester\0"; $p.="\0" while length($p)%12; $i=0; print join "", map { chr(ord($_)^$k[$i++%11]) } split //,$p' > /private/etc/kcpassword; chmod 600 /private/etc/kcpassword
  defaults write /Library/Preferences/com.apple.loginwindow autoLoginUser tester; defaults write /Library/Preferences/com.apple.loginwindow autoLoginUserUID 501; sleep 2; echo "DONE user"; off
}
settle() {
  U="launchctl asuser 501 sudo -u tester defaults"; killall "Setup Assistant" 2> /dev/null; $U -currentHost write com.apple.loginwindow MiniBuddyLaunch -bool false; $U write com.apple.loginwindow MiniBuddyLaunch -bool false
  for k in AutomaticCheckEnabled AutomaticDownload AutomaticallyInstallMacOSUpdates; do defaults write /Library/Preferences/com.apple.SoftwareUpdate $k -bool false; done; echo "DONE settle"; off
}
look() { pgrep -lx "Setup Assistant|Dock|Finder"; pgrep -x Dock > /dev/null && pgrep -x Finder > /dev/null || fail "no desktop"; echo "DONE look"; off; }
# On a copy of the test user's disk: its next starts are for one app, without the desktop. one_app (build.sh) writes the files of one-app/.
alone() {
  one_app; for _ in $(seq 300); do pgrep -x Dock > /dev/null && break; sleep 0.1; done # the login that runs needs the password's service, which quick-login.sh ends
  bash quick-login.sh tester uvm-tester || echo "the login stays as slow as Apple's"
  bash prepare.sh 501 agents-kept.txt services-off.txt || fail "launchd's list of what is switched off"
  cp open.sh /Library/uvm/open-app && cat > /Library/uvm/hands << 'H' || fail "our programs"
#!/bin/sh
until launchctl print gui/501/dev.uvm.app > /dev/null 2>&1; do sleep 0.05; done
exec launchctl asuser 501 /Library/uvm/uvm-window --hands
H
  chmod 755 /Library/uvm/*; echo "DONE alone"; sync; (sleep 0.5; reboot -q -h || halt -q) > /dev/null 2>&1 &
}
off() { sync; sleep 2; (sleep 1; shutdown -h now) > /dev/null 2>&1 & }
