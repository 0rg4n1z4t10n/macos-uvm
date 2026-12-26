# 5: Ruby from the dated release, and what is built on it.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare basics cc git ruby cocoapods fastlane || exit 1
round ruby basics cc git ruby cocoapods fastlane
summary
