# The VM with everything, and the app built for the Simulator.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
simvm || { savelogs 603; exit 1; }
g -t 120 'xcrun --version; xcodebuild -version; xcrun simctl list devices | tail -4; xcrun simctl list runtimes'
g "launchctl bootout system/com.apple.diagnosticd"
g -t 1200 "/usr/local/uvm/app.sh sim; grep 'Install Failed' /uvm/work/sim.log"; savelogs 603
