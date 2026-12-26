# Rounds 3 and 4 of script 492's comparison.
"$GITHUB_WORKSPACE/vmm/kernel/ours.sh" serial || exit 1
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"; . "$K/settings.sh"
round 3 apple ours; round 4 apple ours; averages apple ours; "$B/vm-down.sh"
