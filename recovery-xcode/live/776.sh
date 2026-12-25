#now
# What lsd did from 11:32:20 on, while nothing else ran.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
u -t 100 'S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl; $S spawn booted log show --start "$(date -v-4M "+%Y-%m-%d %H:%M:%S")" --end "$(date -v-230S "+%Y-%m-%d %H:%M:%S")" --info --debug --style compact > /uvm/tmp/lsd.log 2>&1; wc -l < /uvm/tmp/lsd.log; grep -E " lsd\[| containermanagerd\[| installd| CoreSimulatorBridge" /uvm/tmp/lsd.log | cut -c1-330 | head -60'
