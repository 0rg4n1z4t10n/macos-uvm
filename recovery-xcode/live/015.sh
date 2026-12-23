#now
trap 'echo "[exit]"' EXIT
cd "$OUT"; T=$GITHUB_WORKSPACE/recovery-xcode/tools; X=/Applications/Xcode.app/Contents; D=$X/Developer
while pgrep -f cmd-11.sh > /dev/null; do sleep 2; done
python3 $T/services.py /tmp/rec coresim=/Library/Developer/PrivateFrameworks/CoreSimulator.framework xcode=$X/SharedFrameworks:$X/Frameworks:$D/usr | cut -c1-190
echo "== plug-ins and frameworks xcodebuild opened"
awk -F'\t' '$1=="xcodebuild" || $1=="SWBBuildService" {print $2}' opens.txt | grep -oE "^/Applications/[^ ]*/Contents/(PlugIns|SharedFrameworks|Frameworks|Developer/Platforms)/.*\.(ideplugin|framework|dvtplugin)/" | sort -u > opened.txt; wc -l opened.txt
list=$(while read p; do n=$(basename "$p"); n=${n%.*}; for f in "$p/Contents/MacOS/$n" "$p/$n" "$p/Versions/A/$n"; do [ -f "$f" ] && { echo "$f"; break; }; done; done < opened.txt | sort -u | tr '\n' ':')
export EXTRA_RPATHS=$X/SharedFrameworks:$X/Frameworks:$X/PlugIns
python3 $T/missing.py /tmp/rec /tmp/rec/System/Library/dyld/dyld_shared_cache_x86_64.map miss "xcodebuild_all=${list%:}" ide=$X/Frameworks/IDEFoundation.framework/Versions/A/IDEFoundation:$X/SharedFrameworks/DVTFoundation.framework/Versions/A/DVTFoundation xctest=$D/Platforms/MacOSX.platform/Developer/Library/Frameworks:$X/SharedFrameworks/DTServiceHub.app
for g in ide xcodebuild_all; do echo "== $g needs"; awk -F'\t' '$2=="needed" {n=$1; sub(/.*\//,"",n); by=$3; printf "%s<%s ", n, by}' miss-$g.txt; echo; done
