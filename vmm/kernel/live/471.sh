# Does everything together start every time? Boots 10 to 14 of it, one after the other.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"; . "$K/settings.sh"
for r in 10 11 12 13 14; do try best $r; done; averages best; "$B/vm-down.sh"
