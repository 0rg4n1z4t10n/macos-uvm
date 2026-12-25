# CocoaPods once more, now with the names that DTrace leaves to the linker allowed.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare git cocoapods || exit 1
round pods git basics cocoapods
summary
