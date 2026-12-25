#now
# 728's tests run as root, where iOS's backboardd waits for itself: end them.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
pkill -f cmd-728.sh; g -t 10 'killall xcodebuild'
