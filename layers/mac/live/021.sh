# Session 3 (session 2, run 51754281384, results in docs/apps.md): what failed there, with its fix. Homebrew first.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare git cc homebrew cocoapods fastlane java node python ruby go || exit 1
round brew git basics cc homebrew
summary
