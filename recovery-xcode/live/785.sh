#now
# iOS is idle but never "booted": who should say so.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
u -t 110 '/tmp/stacks.sh CoreSimulatorBridge CoreSimulatorService > /uvm/tmp/st.txt 2>&1; grep -v "libdispatch\|libsystem\|dyld" /uvm/tmp/st.txt | head -90
S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl; time $S spawn booted log show --last 25m --style compact --predicate "process == \"launchd_sim\" AND eventMessage CONTAINS \"failed lookup\"" 2>/dev/null | sed "s/.*failed lookup: name = //; s/, error.*//" | cut -c1-120 | sort | uniq -c | sort -rn | head -45'
g -t 20 'grep -v "^ *$" /tmp/bs.txt | tail -4; tail -30 /Users/runner/Library/Logs/CoreSimulator/CoreSimulator.log | cut -c1-260'
