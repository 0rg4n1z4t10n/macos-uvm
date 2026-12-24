# Rounds 3 and 4 of 4: single changes on top of everything together (settings.sh).
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"; . "$K/settings.sh"
round 23 best low nbuf2048 nousb; round 24 best low nbuf2048 nousb; averages best low nbuf2048 nousb; "$B/vm-down.sh"
