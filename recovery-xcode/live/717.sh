#now
# Script 708's unit tests can't pass with an iPhone that hangs: end them.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"; VM=layervm
g -t 20 'killall xcodebuild; sleep 2; killall -9 xcodebuild; tail -2 /tmp/bs.txt'
