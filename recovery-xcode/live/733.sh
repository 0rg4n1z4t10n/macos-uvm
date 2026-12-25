#now
# The tests of 732 run as root, where iOS's backboardd waits for itself (728): end them.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
pkill -f cmd-732.sh; g -t 10 'killall xcodebuild'
