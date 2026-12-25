# Firefox and Chrome without a window, on stand-ins.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare firefox chrome || exit 1
round browsers basics firefox chrome
summary
