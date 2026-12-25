# Did the services switched off on the Mac stay off in the VM? (launchd keeps that list per user, and the VM's user is root.)
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
simvm || exit 1
g -t 200 'S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl; export HOME=/var/root
id=$($S list devices | grep uvm-iphone | grep -oE "[0-9A-F-]{36}" | head -1); d=/uvm/root/Library/Developer/CoreSimulator/Devices/$id/data
ls -l $d/var/db/com.apple.xpc.launchd/ $d/private/var/db/com.apple.xpc.launchd/ 2>&1; for f in $d/var/db/com.apple.xpc.launchd/disabled*; do echo "$f $(plutil -p $f | wc -l)"; plutil -p $f | head -4; done
$S list devices | grep uvm-iphone; $S spawn $id launchctl list > /tmp/l; wc -l /tmp/l; grep -E "healthd|NewsToday|diagnosticd|logd|searchd" /tmp/l; $S spawn $id launchctl print-disabled user/foreground 2>&1 | head -8'
