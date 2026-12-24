# The VM with everything: Xcode's tools, the Simulator's service, and the app built for the Simulator.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
simvm || exit 1
g -t 120 'xcrun --version; xcodebuild -version; xcrun simctl list devices | tail -4'
g "launchctl bootout system/com.apple.diagnosticd; launchctl print system/com.apple.diagnosticd | head -2"
g -t 1200 "/usr/local/uvm/app.sh sim; grep -c 'Install Failed' /uvm/work/sim.log"
savelogs 504
