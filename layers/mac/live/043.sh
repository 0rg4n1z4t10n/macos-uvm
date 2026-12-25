# npm, Go programs that ask for an older Go, a gem with C parts.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare node go cc ruby || exit 1
round tools basics node go cc ruby
summary
