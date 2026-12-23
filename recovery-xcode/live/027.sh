#now
trap 'echo "[exit]"' EXIT
cd "$OUT"
for s in com.apple.CoreSimulator.simdiskimaged com.apple.cvmsServ; do sudo launchctl print system/$s | grep -E "path =|program =|state|type" | head -5; done
launchctl print gui/501/com.apple.CoreSimulator.CoreSimulatorService 2>/dev/null | head -12 || true
launchctl print user/501 | grep -iE "simul" | head; plutil -p /Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/XPCServices/com.apple.CoreSimulator.CoreSimulatorService.xpc/Contents/Info.plist | grep -A12 XPCService
echo "== who links recovery's four own libraries"
grep -rlE --include='*' "AOSUILite.framework|libemptyRecovery" /tmp/rec/usr/libexec /tmp/rec/usr/sbin /tmp/rec/sbin /tmp/rec/System/Library/CoreServices /tmp/rec/System/Installation 2>/dev/null | head -20
echo "== GPU"; ls /tmp/rec/System/Library/Extensions | grep -iE "paravirt|virtual"; ls /System/Library/Extensions | grep -iE "paravirt|virtual"; system_profiler SPDisplaysDataType | head -20; kmutil showloaded 2>/dev/null | grep -i paravirt | cut -c1-150
echo "== sizes"; du -sh /Library/Developer/PrivateFrameworks /Library/Developer/CoreSimulator/Profiles /Library/Developer/CoreSimulator/Caches/dyld/24H241/com.apple.CoreSimulator.SimRuntime.iOS-18-5.22F77 2>/dev/null; df -m /Library/Developer/CoreSimulator/Volumes/iOS_22F77 | tail -1
