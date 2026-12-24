# Does everything together start every time? Boots 5 to 9 of it, one after the other.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"; . "$K/settings.sh"
for r in 5 6 7 8 9; do try best $r; done; averages best; "$B/vm-down.sh"
