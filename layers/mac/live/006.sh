# Apple's own Command Line Tools from this Mac, for frameworks and Swift, and Homebrew on top of them, which insists on them on Intel.
. "$GITHUB_WORKSPACE/layers/mac/lib.sh"
make_layer clt 4096 || exit 1
tests apple clt basics
start brew2 clt homebrew basics git || exit 1
uc exec --timeout 30 -- /Volumes/clt/bin/clt-setup
test_layer homebrew
stop
