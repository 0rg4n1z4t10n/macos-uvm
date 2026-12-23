#now
cd "$GITHUB_WORKSPACE/recovery-xcode"
hdiutil detach -force /tmp/rec 2>/dev/null
echo "== host check of the test project (host, not recovery)"
rm -rf "$OUT/app"; cp -R app "$OUT/app"; cd "$OUT/app"
for c in "generic/platform=iOS Simulator" "generic/platform=iOS"; do
  time xcodebuild -quiet -project Probe.xcodeproj -scheme Probe -destination "$c" -derivedDataPath dd CODE_SIGNING_ALLOWED=NO build 2>&1 | tail -30; echo "rc ${PIPESTATUS[0]}"
done
