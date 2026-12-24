#now
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
g -t 600 "$(cat "$T/../guest/probe.sh")"
