#now
# 739's start hangs back in the kernel: end it, the profile comes next.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
pkill -f cmd-739.sh; down
