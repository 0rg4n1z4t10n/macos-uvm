#now
# Is the iPhone up, whatever bootstatus says? A picture, and whether an app starts.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
u -t 60 'S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl; time $S io booted screenshot /uvm/tmp/now.png; ls -l /uvm/tmp/now.png; $S spawn booted launchctl print system | grep -E "donotdisturb|backboardd|SpringBoard" | head -5'; ctl get /uvm/tmp/now.png log/now.png
g -t 20 'tail -2 /tmp/bs.txt; tail -2 /tmp/profile.txt | cut -c1-150; tail -3 /uvm/work/sim.log | cut -c1-200'
