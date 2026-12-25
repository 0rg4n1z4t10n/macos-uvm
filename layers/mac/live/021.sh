# Session 3: what failed in session 2 (run 51754281384, results in docs/apps.md), with its fix. Each script needs one or two VM starts and nothing of
# the ones before it, as GitHub's Macs get lost. Homebrew first.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare git cc homebrew || exit 1
round brew git basics cc homebrew
summary
