#!/bin/bash
. "$(dirname "$0")/../tools/lib.sh"
export HOME=$work COCOAPODS_DISABLE_STATS=true COCOAPODS_SKIP_UPDATE_MESSAGE=true CP_HOME_DIR=$work/cocoapods
root=(); [ "$(id -u)" = 0 ] && root=(--allow-root)
check version pod --version ${root[@]+"${root[@]}"}
mkdir -p Greeter/Sources && cd Greeter
echo 'public func greet() -> String { "hi" }' > Sources/G.swift
cat > Greeter.podspec <<'RB'
Pod::Spec.new do |s|
  s.name = 'Greeter'
  s.version = '1.0.0'
  s.summary = 'Greets.'
  s.homepage = 'https://example.com/greeter'
  s.license = { :type => 'MIT', :text => 'MIT' }
  s.author = 'uvm'
  s.source = { :git => 'https://example.com/greeter.git', :tag => '1.0.0' }
  s.source_files = 'Sources/*.swift'
  s.swift_version = '5.9'
  s.ios.deployment_target = '15.0'
end
RB
check spec pod ipc spec Greeter.podspec ${root[@]+"${root[@]}"}
cd ..; mkdir -p App && cd App
printf "platform :ios, '15.0'\ninstall! 'cocoapods', :integrate_targets => false\ntarget 'App' do\n  pod 'Greeter', :path => '../Greeter'\nend\n" > Podfile
check install pod install ${root[@]+"${root[@]}"}
check project test -f Pods/Pods.xcodeproj/project.pbxproj
if [ "${NET:-1}" = 1 ]; then
  printf "platform :ios, '15.0'\ninstall! 'cocoapods', :integrate_targets => false\ntarget 'App' do\n  pod 'SnapKit', '5.7.1'\nend\n" > Podfile
  check install-from-cdn pod install ${root[@]+"${root[@]}"}
fi
finish
