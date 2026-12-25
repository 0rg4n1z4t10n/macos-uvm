# npm without LaunchServices, uv with curl's certificates, java's drawing, gems with C parts.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare || exit 1
ALSO=ruby round fixed git basics cc node python java ruby
round gems git basics cc cocoapods fastlane
summary
