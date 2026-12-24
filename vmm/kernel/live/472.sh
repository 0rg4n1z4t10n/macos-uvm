# Rounds 3 and 4 of script 468's comparison and the averages.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"; . "$K/settings.sh"
round 3 refa chunk vblk both; round 4 refa chunk vblk both; averages refa chunk vblk both; "$B/vm-down.sh"
