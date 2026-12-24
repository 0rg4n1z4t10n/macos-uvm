# Rounds 4 and 5 of script 467's comparison and the averages.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"
try() { case $1 in all) quick image "alldrivers-$2" ;; fix) quick image "fix-$2" UVM_VMM_FIXUPS=1 ;; now) quick image "now-$2" UVM_VMM_PAGES_LATER=0 ;; *) quick "drop-$1" "$1-$2" ;; esac; }
round 4 all now fix loaded minimal lean; round 5 all now fix loaded minimal lean; averages alldrivers now fix loaded minimal lean; "$B/vm-down.sh"
