#now
# Ends 128, which compared two copies of the same VMM; 130 does it again with the merged one.
pkill -f "$OUT/cmd-128.sh"; sleep 1; "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
