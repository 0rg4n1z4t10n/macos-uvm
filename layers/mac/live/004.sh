# Homebrew, then the Ruby programs, whose layers compile gems.
. "$GITHUB_WORKSPACE/layers/mac/lib.sh"
tests brew homebrew cc basics git
for t in "cocoapods 1024" "fastlane 1024"; do set -- $t; make_layer "$1" "$2"; done
tests gems cocoapods fastlane basics git
