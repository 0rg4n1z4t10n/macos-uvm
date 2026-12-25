# The iPhone again in the same VM, one change more each time, then the UI test.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
again() { local t=$SECONDS; echo "== $1"; g -t 700 /usr/local/uvm/restart.sh | cut -c1-170; echo "on the Mac's clock: $((SECONDS - t)) s"; }
g "launchctl list | grep -E 'coreaudiod|diagnosticd'; launchctl print-disabled user/0 | head -5"
again "without the audio service"
g -t 200 'S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl; export HOME=/var/root
id=$($S list devices | grep uvm-iphone | grep -oE "[0-9A-F-]{36}" | head -1); while read -r l; do $S spawn $id launchctl disable user/foreground/$l; done < /uvm/ios-off.txt; $S spawn $id launchctl list | grep -E "healthd|searchd|routined|diagnosticd"; find /uvm/root /private/var -name "disabled*" -mmin -10 2> /dev/null | head'
again "and without the iOS services no test needs"
g "launchctl bootout system/com.apple.diagnosticd"
again "and without the VM's diagnosticd"
g -t 900 "/usr/local/uvm/app.sh uitest"; ctl get /uvm/work/uitest.log log/uitest629.log
g -t 900 "/usr/local/uvm/app.sh test" | tail -4
