#now
# Does Xcode's dtarbiter start in the VM?
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
g -t 200 'x=/Volumes/uvmxcode/Xcode.app/Contents/SharedFrameworks/DVTInstrumentsFoundation.framework/Versions/A/XPCServices
for p in $(pgrep -x DTServiceHub); do echo "== $p"; launchctl print pid/$p 2>&1 | grep -vE "=> |^$" | head -60; done
ps axo pid,ppid,stat,etime,command | grep -iE "dtarbiter|dtsecurity|xpcproxy" | grep -v grep | cut -c1-200
ps axo pid,ppid,stat,etime,command | awk "\$3 ~ /[ZTU]/" | cut -c1-200 | head
for s in dtarbiter dtsecurity; do b=$(ls $x/com.apple.dt.instruments.$s.xpc/Contents/MacOS/* | head -1); echo "== $b"; codesign -dv --entitlements - "$b" 2>&1 | tail -25; codesign -v "$b" 2>&1; (DYLD_PRINT_LIBRARIES=0 "$b" 2>&1 & q=$!; sleep 3; kill -9 $q; wait $q; echo "rc $?") 2>&1 | head -20; done
grep -iE "arbiter|DTServiceHub|xpcproxy|dtsecurity" /var/log/system.log | tail -15 | cut -c1-400'
echo; plutil -p /Applications/Xcode.app/Contents/SharedFrameworks/DVTInstrumentsFoundation.framework/Versions/A/XPCServices/com.apple.dt.instruments.dtarbiter.xpc/Contents/Info.plist | grep -A12 XPCService
