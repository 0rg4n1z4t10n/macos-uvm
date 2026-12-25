#!/bin/bash
. "$(dirname "$0")/../tools/lib.sh"
export HOME=$work FASTLANE_SKIP_UPDATE_CHECK=1 FASTLANE_OPT_OUT_USAGE=1 FASTLANE_HIDE_CHANGELOG=1 CI=1
mkdir -p App/fastlane && cd App
cat > fastlane/Fastfile <<'RB'
default_platform(:ios)
platform :ios do
  desc "adds"
  lane :add do |options|
    File.write(File.join(Dir.home, "sum"), (options[:a].to_i + options[:b].to_i).to_s)
    sh("echo", "from a shell")
  end
end
RB
LIMIT=300 check version fastlane --version
check lanes fastlane lanes
check lane fastlane ios add a:40 b:2
same result 42 cat "$HOME/sum"
check action fastlane run is_ci
finish
