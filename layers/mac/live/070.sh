# fastlane with a stand-in for xcode-select, and Zed's command.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare git fastlane zed || exit 1
round lane basics git fastlane zed
summary
