# The iPhone's first start in a new VM, three ways. renamed: the iPhone from the Mac, with its app database under the name that root's Simulator looks for; log: the disk of 723 without the logging service, the VM's and iOS's; off: that disk without the 71 services no test needs.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"; [ -s ios/disk.map ] && export IOSDISK=ios/disk.map
for v in renamed log off; do
  from=warm.dmg; [ $v = renamed ] && from=fresh.dmg
  down > /dev/null 2>&1; cp -c $from work.dmg; simvm > /dev/null || { echo "$v: no VM"; continue; }
  g 'rm -f /private/var/tmp/com.apple.CoreSimulator.SimDevice.*/disabled*.plist'
  l=; [ $v = log ] && l=com.apple.diagnosticd; [ $v = off ] && l=$(cat ios-off.txt)
  [ $v = renamed ] && g 'cd /uvm/root/Library/Developer/CoreSimulator/Devices/*-*-*/data/var/db/lsd && for f in com.apple.LaunchServices-*; do mv $f System-$f; mv SystemDataOnly-$f SystemDataOnly-System-$f; done; ls'
  [ -n "$l" ] && g "for d in /uvm/root/Library/Developer/CoreSimulator/Devices/*-*-*; do t=/private/var/tmp/com.apple.CoreSimulator.SimDevice.\${d##*/}; mkdir -p \$t; f=\$t/disabled.plist; { echo '<plist version=\"1.0\"><dict>'; for s in $(tr '\n' ' ' <<< "$l"); do echo \"<key>\$s</key><true/>\"; done; echo '</dict></plist>'; } > \$f; plutil -lint \$f; done"
  [ $v = log ] && g 'launchctl bootout system/com.apple.diagnosticd'
  g -t 900 "WAIT=600 /usr/local/uvm/simboot.sh" > "log/boot734-$v.txt"
  echo "== $v: $(grep -E '^boot' "log/boot734-$v.txt" | tr '\n' ' ')"; g 'cd /uvm/root/Library/Developer/CoreSimulator/Devices/*-*-*/data/var/db/lsd && ls -lT; uptime'
  sed -n '/processor time/,/== Core/p' "log/boot734-$v.txt" | sed -n 2,7p | sed -E 's|/.*/||' | cut -c1-70
done
