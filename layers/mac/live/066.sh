# CocoaPods and fastlane, whose gems are compiled while the layers are made, and the compiler's own test with its new check for missing functions.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare git cc cocoapods fastlane || exit 1
round pods git basics cc cocoapods
round lane git basics fastlane
summary
