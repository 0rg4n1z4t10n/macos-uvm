# Every kind of change on the host once more, with attributes that macOS keeps for a second.
for n in 036 037 038; do echo "=== $n"; (. "$GITHUB_WORKSPACE/vmm/ports/$n.sh") 2>&1; done
