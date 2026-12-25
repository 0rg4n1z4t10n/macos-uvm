# The iPhone's first start in a new VM, in turns: without the logging service (the VM's and iOS's), without the first or the second half of the services no test needs. 718 has the start with all.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
for v in log first second; do
  down > /dev/null 2>&1; cp -c fresh.dmg work.dmg; simvm > /dev/null || { echo "$v: no VM"; continue; }
  case $v in
    log) l=com.apple.diagnosticd ;;
    first) l=$(head -36 ios-off.txt) ;;
    second) l=$(tail -n +37 ios-off.txt) ;;
  esac
  g "for f in /private/var/tmp/com.apple.CoreSimulator.SimDevice.*/disabled*.plist; do { echo '<plist version=\"1.0\"><dict>'; for s in $(tr '\n' ' ' <<< "$l"); do echo \"<key>\$s</key><true/>\"; done; echo '</dict></plist>'; } > \$f; plutil -lint \$f; done"
  [ $v = log ] && g 'launchctl bootout system/com.apple.diagnosticd'
  g -t 640 "WAIT=600 /usr/local/uvm/simboot.sh" > "log/boot726-$v.txt"
  echo "== $v: $(grep -E '^boot' "log/boot726-$v.txt" | tr '\n' ' ')"; sed -n '/processor time/,/== Core/p' "log/boot726-$v.txt" | sed -n 2,7p | sed -E 's|/.*/||' | cut -c1-70
done
