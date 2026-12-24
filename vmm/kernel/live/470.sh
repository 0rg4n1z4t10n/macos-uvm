# Rounds 4 and 5 of script 467's comparison and the averages.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"
try() { case $1 in all) direct image "alldrivers-$2" ;; *) direct "drop-$1" "$1-$2" ;; esac; }
round 4 all loaded minimal lean; round 5 all loaded minimal lean; averages alldrivers loaded minimal lean; "$B/vm-down.sh"
