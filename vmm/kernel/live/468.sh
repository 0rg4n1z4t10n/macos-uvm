# Rounds 2 and 3 of script 467's comparison.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"
try() { case $1 in all) quick image "alldrivers-$2" ;; fix) quick image "fix-$2" UVM_VMM_FIXUPS=1 ;; *) quick "drop-$1" "$1-$2" ;; esac; }
round 2 all fix loaded minimal lean; round 3 all fix loaded minimal lean; "$B/vm-down.sh"
