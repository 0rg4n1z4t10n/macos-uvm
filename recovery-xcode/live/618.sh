#now
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
g -t 400 "$(cat "$T/../guest/stuck.sh")"
