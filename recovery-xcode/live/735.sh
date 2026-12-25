# As 733's start, a normal user's iPhone from the Mac, two ways: log: without the logging service, the VM's and iOS's; off: without the 71 services no test needs.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"; [ -s ios/disk.map ] && export IOSDISK=ios/disk.map
for v in log off; do
  down > /dev/null 2>&1; cp -c fresh.dmg work.dmg; simvm > /dev/null || { echo "$v: no VM"; continue; }
  u id > /dev/null; l=$(cat ios-off.txt); [ $v = log ] && { l=com.apple.diagnosticd; g 'launchctl bootout system/com.apple.diagnosticd'; }
  g "for d in /uvm/root/Library/Developer/CoreSimulator/Devices/*-*-*; do t=/private/var/tmp/com.apple.CoreSimulator.SimDevice.\${d##*/}; mkdir -p \$t; f=\$t/disabled.plist; { echo '<plist version=\"1.0\"><dict>'; for s in $(tr '\n' ' ' <<< "$l"); do echo \"<key>\$s</key><true/>\"; done; echo '</dict></plist>'; } > \$f; plutil -lint \$f; chown -R 501:20 \$t; done"
  u -t 900 "WAIT=600 /tmp/simboot.sh" > "log/boot735-$v.txt"
  echo "== $v: $(grep -E '^boot' "log/boot735-$v.txt" | tr '\n' ' ')"; sed -n '/processor time/,/== Core/p' "log/boot735-$v.txt" | sed -n 2,7p | sed -E 's|/.*/||' | cut -c1-70
done
u -t 300 "/tmp/sign.sh certificate"
