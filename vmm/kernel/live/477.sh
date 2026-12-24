# The last script of a session: TSC deadlines for the timer (settings.sh: tscd), two boots against two. If the Mac is lost in it, it
# isn't tried again.
ls "$OUT"/log/477-lost*.log > /dev/null 2>&1 && { echo "a Mac was lost in this script before"; exit 0; }
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"; . "$K/settings.sh"
round 31 best tscd; round 32 best tscd; averages best tscd; "$B/vm-down.sh"
