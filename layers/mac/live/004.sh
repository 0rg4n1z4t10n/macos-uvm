# Homebrew.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare || exit 1
round brew git basics cc homebrew
summary
