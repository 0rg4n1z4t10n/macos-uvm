#!/bin/bash
# In the VM with a network, as root after setup.sh: git, a Swift package that comes from GitHub, and tools of Xcode that need zsh or Instruments' libraries.
: "${HOME:=/var/root}"; export HOME DEVELOPER_DIR=/uvm/Xcode.app/Contents/Developer TMPDIR=/uvm/tmp/
w=/uvm/work/online; rm -rf $w; mkdir -p $w/Sources/Three "$HOME/Library/Caches" "$HOME/Library/Logs" "$HOME/Library/Application Support"; cd $w || exit 1
try() { # SECONDS NAME COMMAND...
  local limit=$1 name=$2 t=$SECONDS out rc; shift 2
  out=$(/usr/bin/perl -e 'alarm shift; exec @ARGV' "$limit" "$@" 2>&1 < /dev/null); rc=$?
  echo "$name: rc $rc, $((SECONDS - t)) s"; grep -vE '^[[:space:]]*$' <<< "$out" | tail -"${N:-3}" | cut -c1-240 | sed 's/^/    /'
}
try 30 "names and HTTPS" curl -sS -o /dev/null -w '%{http_code} in %{time_total} s\n' https://github.com
try 30 "git" git --version
try 120 "git clone" git clone -q --depth 1 https://github.com/apple/swift-argument-parser clone
printf '// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "Three", dependencies: [.package(url: "https://github.com/apple/swift-argument-parser", exact: "1.5.0")], targets: [.executableTarget(name: "Three", dependencies: [.product(name: "ArgumentParser", package: "swift-argument-parser")])])\n' > Package.swift
printf 'import ArgumentParser\n@main struct Three: ParsableCommand { mutating func run() { print("three") } }\n' > Sources/Three/Three.swift
try 400 "Swift package with one from GitHub, built and run" swift run
try 60 "Instruments' recorder lists devices" xcrun xctrace list devices
try 90 "devices" xcrun devicectl list devices
try 60 "altool" xcrun altool --version
try 60 "notarytool" xcrun notarytool --version
