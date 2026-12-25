# The iPhone's first start in a new VM, in turns: as it is, and with no diagnosticd in the VM and in iOS (they pass iOS's log on).
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
for r in 1 2; do for v in with without; do
  down > /dev/null 2>&1; cp -c fresh.dmg work.dmg; simvm > /dev/null || { echo "$r $v: no VM"; continue; }
  if [ $v = without ]; then
    g 'launchctl bootout system/com.apple.diagnosticd; for f in /private/var/tmp/com.apple.CoreSimulator.SimDevice.*/disabled.plist; do plutil -replace com\.apple\.diagnosticd -bool true $f; plutil -p $f | grep diagnosticd; done'
  fi
  g -t 1000 "WAIT=900 /usr/local/uvm/simboot.sh" > "log/boot721-$r-$v.txt"
  echo "== $r $v: $(grep -E '^boot' "log/boot721-$r-$v.txt" | tr '\n' ' ')"; sed -n '/processor time/,/== Core/p' "log/boot721-$r-$v.txt" | sed -n 2,7p | sed -E 's|/.*/||' | cut -c1-70
done; done
