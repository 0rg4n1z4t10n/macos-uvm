#!/bin/sh
# A job of a full 10.7 to 10.12's launchd. In the first start it makes the user "tester", who logs in by itself from then on; in later ones it tells the console when the
# desktop is there and, 40 s after that or after what a disk with orders asks for (../../tests), ends the start. Terminal is opened by a job of the user's session.
exec > /dev/console 2>&1
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
echo UVM-FIRST; sw_vers
until dscl . -list /Users > /dev/null 2>&1; do sleep 0.2; done
if [ ! -d /Users/tester ]; then
  u='dscl . -create /Users/tester'
  $u; $u UserShell /bin/bash; $u RealName Tester; $u UniqueID 501; $u PrimaryGroupID 20; $u NFSHomeDirectory /Users/tester
  dscl . -passwd /Users/tester tester; dscl . -append /Groups/admin GroupMembership tester
  createhomedir -c -u tester > /dev/null; [ -d /Users/tester ] || mkdir -p /Users/tester/Library/Preferences
  printf 'echo UVM-SHELL in Terminal > /dev/console; sw_vers; ls /\n' > /Users/tester/.bash_profile
  defaults write /Library/Preferences/com.apple.loginwindow autoLoginUser tester
  printf '\011\354\041\127\267\316\335\352\243\271\037\175' > /etc/kcpassword; chmod 600 /etc/kcpassword
  p=/Users/tester/Library/Preferences/com.apple.SetupAssistant
  for k in DidSeeCloudSetup DidSeeSyncSetup DidSeeSyncSetup2 DidSeeSiriSetup; do defaults write $p $k -bool true; done
  defaults write $p LastSeenCloudProductVersion "$(sw_vers -productVersion)"; defaults write $p LastSeenBuddyBuildVersion "$(sw_vers -buildVersion)"
  chown -R tester:staff /Users/tester
  id tester; ls -la /Users/tester; echo UVM-USER made; sleep 20; sync; reboot
fi
i=0; until ps -axc -o command | grep -qx Dock; do i=$((i + 1)); [ $i -lt 1500 ] || break; sleep 0.2; done
echo UVM-DOCK there
for d in 1 2 3 4 5 6 0; do
  [ "$(dd if=/dev/disk$d bs=512 count=1 2> /dev/null | head -c 12)" = '#UVM-ORDERS ' ] || continue
  dd if=/dev/disk$d bs=1048576 count=1 2> /dev/null | tr -d '\000' > /var/tmp/orders
  sh /var/tmp/orders $d; reboot; exit
done
sleep 40
ps -axo pid,time,comm | sort -k2 -r | head -40; df -k /; echo UVM-END; sync; reboot
