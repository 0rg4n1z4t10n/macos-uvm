# Rounds 5 and 6 of script 465's comparison.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"; . "$K/settings.sh"
round 5 new chunk trim best; round 6 new chunk trim best; averages new chunk trim best; "$B/vm-down.sh"
