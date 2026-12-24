#now
# dtarbiter's check of its caller's signature: the same requirements on this Mac and in the VM, and dtarbiter's own words.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
r=Contents/SharedFrameworks/DVTInstrumentsFoundation.framework/Versions/A
a=$(readlink -f /Applications/Xcode.app)/$r/XPCServices/com.apple.dt.instruments.dtarbiter.xpc/Contents/MacOS/com.apple.dt.instruments.dtarbiter
strings -a "$a" | grep -iE 'anchor|identifier|requirement|validity|entitle|lock file|%@.*path|/var|/tmp|\.lock' | head -40
c='for q in "anchor apple" "anchor apple generic" "identifier com.apple.dt.DTServiceHub" "identifier com.apple.dt.DTServiceHub and anchor apple"; do codesign -v -R="$q" "$h" 2>&1 | tail -2; echo "rc $? [$q]"; done; codesign -d -r- "$h" 2>&1 | tail -2; codesign -dvv "$h" 2>&1 | grep -E "Authority|flags|Identifier|Platform"; ls -la /private/var/db/DevTools /private/var/run/*rbiter* /private/tmp /tmp/ /var/db/*rbit* 2> /dev/null | head -30; DevToolsSecurity -status 2>&1; csrutil status'
echo "== Mac"; h=$(readlink -f /Applications/Xcode.app)/$r/Resources/DTServiceHub bash -c "$c"
log show --last 120m --style compact --predicate 'process CONTAINS "dtarbiter" OR (process == "DTServiceHub" AND eventMessage CONTAINS "rbit")' 2>&1 | grep -v "libxpc\|CoreFoundation" | cut -c1-260 | tail -25
echo "== VM"; g -t 120 "h=/Volumes/uvmxcode/Xcode.app/$r/Resources/DTServiceHub; $c; grep -aE 'arbit|DTServiceHub' /var/log/system.log | tail -12 | cut -c1-330; tail -2 /uvm/work/uitest.log | cut -c1-600"
