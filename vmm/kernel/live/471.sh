# Rounds 5 and 6 of script 469's comparison.
"$GITHUB_WORKSPACE/vmm/kernel/ours.sh" serial || exit 1
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"; . "$K/settings.sh"
round 5 apple ours; round 6 apple ours; averages apple ours; "$B/vm-down.sh"
