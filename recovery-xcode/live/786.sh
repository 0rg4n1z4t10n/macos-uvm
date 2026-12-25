#now
# nanoregistryd on in the running iPhone: does CoreSimulatorBridge report the start then. 780 waits meanwhile, or it would stop the VM.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
pkill -STOP -f cmd-780.sh
cat > bridge.sh <<'G'
S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl
R="$(ls -d /Volumes/ios/Library/Developer/CoreSimulator/Profiles/Runtimes/*/Contents/Resources/RuntimeRoot)"
l() { echo "launchctl $*"; $S spawn booted launchctl "$@" 2>&1 | tail -3; }
for s in com.apple.nanoregistryd com.apple.nanoregistrylaunchd; do
  p=$(ls "$R"/System/Library/Launch*/$s.plist 2> /dev/null | head -1); echo "$s: $p"
  l enable system/$s; l enable user/501/$s; [ "$p" ] && l bootstrap system "$p"
done
$S spawn booted launchctl list | grep -iE "nanoreg|SimulatorBridge"
b=$($S spawn booted launchctl list | awk '/SimulatorBridge/ {print $1}'); kill -9 $b; sleep 3
($S bootstatus booted > /tmp/bs2.txt 2>&1 &) ; sleep 25; tail -4 /tmp/bs2.txt; $S spawn booted launchctl list | grep -iE "nanoreg|SimulatorBridge"
G
put bridge.sh; u -t 110 "bash /tmp/bridge.sh"
