# The build layer again, now with iOS's library cache: is its first build fast?
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down; unset BOOT SYSLIB; "$T/trylayers.sh" build
