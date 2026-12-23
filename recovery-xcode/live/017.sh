#now
trap 'echo "[exit]"' EXIT
cd "$OUT"; T=$GITHUB_WORKSPACE/recovery-xcode/tools
echo "== host-side programs started"; awk -F'\t' '$1=="EXEC"{print $2}' opens.txt | awk '{print $1}' | grep -v "simruntime\|Veertu\|/CoreSimulator/Devices/" | sort | uniq -c | sort -rn | cut -c1-200 | head -90
echo "== programs that opened files (host side)"; cut -f1 opens.txt | sort | uniq -c | sort -rn | head -60 | awk '{printf "%s:%s ",$2,$1}'; echo
P='^(xcodebuild|SWBBuildService|clang|clang-stat-cache|ld|swift-frontend|swiftc|swift-driver|actool|ibtool|ibtoold|IBAgent.*|AssetCatalogSimula.*|AssetCatalogAgent.*|simctl|com\.apple\.CoreSi.*|simdiskimaged|SimLaunchHost.*|SimulatorTrampoline|SimRender.*|SimStream.*|SimAudio.*|SimMetal.*|SimulatorKit.*|launchd_sim|CoreDeviceService|codesign|touch|builtin.*|derq|dsymutil|testmanagerd|xctest|DTServiceHub|xpcproxy.*|lipo|libtool|appintentsmeta.*|MTLCompiler.*|cvms.*)\t'
grep -E "$P" opens.txt | grep -vE $'\t/Library/Developer/' > opens-host.txt; wc -l opens-host.txt; python3 $T/trace.py /tmp/rec opens-host.txt | cut -c1-260
