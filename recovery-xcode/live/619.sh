# Does iOS start faster when the VM's own diagnosticd isn't there to take iOS's log? The same iPhone, in turns.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
simvm || exit 1
P=/System/Library/LaunchDaemons/com.apple.diagnosticd.plist
for r in 1 2 3; do for v in with without; do
  [ $v = with ] && g "launchctl bootstrap system $P" 2> /dev/null || g "launchctl bootout system/com.apple.diagnosticd" 2> /dev/null
  echo "== $r $v"; g -t 600 "/usr/local/uvm/restart.sh" || exit 1
done; done
