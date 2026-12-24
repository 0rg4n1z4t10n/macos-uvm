# Does everything together start every time? Five more boots of it, one after the other.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"; . "$K/settings.sh"
for r in 10 11 12 13 14; do try best $r; done; averages best; "$B/vm-down.sh"
