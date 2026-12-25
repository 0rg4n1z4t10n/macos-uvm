# CocoaPods, whose gems are compiled while the layer is made.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare git cocoapods || exit 1
round pods git basics cocoapods
summary
