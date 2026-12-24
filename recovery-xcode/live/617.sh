#now
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
g -t 1700 "WAIT=200; $(cat "$T/../guest/probe.sh")"
echo; echo "=== while the test runs"; g -t 2000 "AFTER=xcodebuild WAIT=200; $(cat "$T/../guest/probe.sh")"
