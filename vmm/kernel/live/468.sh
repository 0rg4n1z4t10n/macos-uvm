# Rounds 2 and 3 of script 467's comparison.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"
try() { case $1 in all) quick image "alldrivers-$2" ;; *) quick "drop-$1" "$1-$2" ;; esac; }
round 2 all loaded minimal lean; round 3 all loaded minimal lean; "$B/vm-down.sh"
