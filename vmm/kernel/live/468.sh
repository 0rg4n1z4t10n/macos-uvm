# Rounds 1 and 2 of 4: single changes on top of everything together (settings.sh).
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"; . "$K/settings.sh"
round 21 best low nbuf2048 nousb; round 22 best low nbuf2048 nousb; averages best low nbuf2048 nousb; "$B/vm-down.sh"
