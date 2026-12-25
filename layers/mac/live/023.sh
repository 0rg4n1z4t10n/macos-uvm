# Gems with C parts, Java's drawing.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare git cc ruby cocoapods fastlane java || exit 1
round gems git basics cc ruby cocoapods fastlane java
summary
