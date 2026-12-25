#now
# Beside script 708: iOS's jobs and which don't run, and what navd's loop says.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"; VM=layervm
g -t 50 'S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl; id=$($S list devices | grep uvm-iphone | grep -oE "[0-9A-F-]{36}" | head -1); $S spawn $id launchctl list | awk "\$1 == \"-\" && \$2 != 0" | head -20; $S spawn $id launchctl print-disabled user/foreground | grep -c -E "disabled|true"; tail -3 /tmp/bs.txt; tail -3 /tmp/profile.txt | cut -c1-120'
