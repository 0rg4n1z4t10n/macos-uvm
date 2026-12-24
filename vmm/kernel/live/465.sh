# Rounds 3 and 4: the VMM's default settings (new) against two single changes and everything together (settings.sh).
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"; . "$K/settings.sh"
round 3 new chunk trim best; round 4 new chunk trim best; averages new chunk trim best; "$B/vm-down.sh"
