# The profile of script 462 for our kernel with the same drivers, to see where it is quicker than Apple's.
PROFILE=serial . "$GITHUB_WORKSPACE/vmm/kernel/live/462.sh"
"$B/vm-down.sh"
