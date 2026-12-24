# On the direct boot with Apple's kernel: which drivers. Three boots each, in turns.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"
try() { direct "apple-$1" "$1-$2"; }
turns 3 loaded minimal lean
"$B/vm-down.sh"
