#now
# Why diagnosticd and appprotectiond of iOS never rest.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
u -t 55 '/tmp/stacks.sh appprotectiond | grep -v "libdispatch\|libsystem_pthread" | head -70'
u -t 45 'S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl; ps axo pid,ppid,command | grep -E "log |diagnosticd|logd_helper" | grep -v grep | cut -c1-200; $S spawn booted log show --last 5s --style compact 2>&1 | tail -25 | cut -c1-230'
