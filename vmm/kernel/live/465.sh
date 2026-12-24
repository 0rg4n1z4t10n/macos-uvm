# Round 3 of 4: the plain start, everything so far with nbuf=1024 and without, single changes on top of that, and all of them (settings.sh).
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"; . "$K/settings.sh"
round 3 plain refa new chunk ahci link trim best; averages plain refa new chunk ahci link trim best; "$B/vm-down.sh"
