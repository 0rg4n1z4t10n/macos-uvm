# The default with the shorter kext list (trim) against everything that saves time in its stage (more), four rounds.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"; . "$K/settings.sh"
for r in 51 52 53 54; do round $r trim more; done; averages trim more; "$B/vm-down.sh"
