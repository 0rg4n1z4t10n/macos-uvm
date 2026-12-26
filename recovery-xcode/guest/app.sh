#!/bin/bash
# In the VM: app.sh device|sim|test|uitest: build /uvm/app with xcodebuild, or
# run its tests in the uvm-iphone Simulator.
here=$(cd "$(dirname "$0")" && pwd)
: "${HOME:=/var/root}"; export HOME DEVELOPER_DIR=/uvm/Xcode.app/Contents/Developer TMPDIR=/uvm/tmp/
cd /uvm/app || exit 1
id=$(/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl list devices | grep uvm-iphone | grep -oE '[0-9A-F-]{36}' | head -1)
x=(xcodebuild -project Probe.xcodeproj -scheme Probe -derivedDataPath /uvm/work/dd CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO)
case $1 in
  device) x+=(-configuration Release -destination generic/platform=iOS build) ;;
  sim) x+=(-destination "platform=iOS Simulator,id=$id" build-for-testing) ;;
  test) x+=(-collect-test-diagnostics never -destination "platform=iOS Simulator,id=$id" -parallel-testing-enabled NO -only-testing:ProbeTests test-without-building) ;;
  uitest) x+=(-collect-test-diagnostics never -destination "platform=iOS Simulator,id=$id" -parallel-testing-enabled NO -only-testing:ProbeUITests test-without-building) ;;
esac
t=$SECONDS; "${x[@]}" > "/uvm/work/$1.log" 2>&1 & p=$!
while sleep 5; kill -0 $p 2> /dev/null; do
  [ $(((SECONDS - t) % 120)) -lt 5 ] || continue
  echo "-- $((SECONDS - t)) s: $(tail -1 "/uvm/work/$1.log" | cut -c1-160)"
  grep -aE "roleaccountd|rbiter|DTServiceHub" /var/log/system.log | grep -v "window system\|server port\|port lookup\|Invalid display" | tail -3 | cut -c1-260
  ps axo %cpu,time,command | sort -rn | head -4 | sed -E 's|/[^ ]*/||' | cut -c1-90
  [ -n "${stuck:-}" ] || [ $((SECONDS - t)) -lt 480 ] || { stuck=1; L=45 "$here/stuck.sh" 2>&1; }
done
wait $p; rc=$?
echo "$1: rc $rc after $((SECONDS - t)) s"
grep -E "error:|fatal|UVM-|\*\*|Test [Cc]ase|Test run|Executed|✔|✘" "/uvm/work/$1.log" | cut -c1-250 | tail -25
[ $rc = 0 ] || tail -15 "/uvm/work/$1.log" | cut -c1-250
[ $rc = 0 ] || grep -aE "roleaccountd|rbitrat|DTServiceHub|testmanagerd" /var/log/system.log | tail -12 | cut -c1-300
exit $rc
