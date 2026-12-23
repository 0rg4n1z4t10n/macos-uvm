#now
cd "$OUT"; while [ ! -s "$OUT/BaseSystem.cdr" ]; do sleep 2; done; T=$GITHUB_WORKSPACE/recovery-xcode/tools
hdiutil attach -nobrowse -readonly -noverify -owners on -imagekey diskimage-class=CRawDiskImage -mountpoint /tmp/rec BaseSystem.cdr | tail -2
X=/Applications/Xcode.app/Contents; D=$X/Developer; TC=$D/Toolchains/XcodeDefault.xctoolchain/usr/bin; CS=/Library/Developer/PrivateFrameworks/CoreSimulator.framework
time python3 $T/missing.py /tmp/rec /tmp/rec/System/Library/dyld/dyld_shared_cache_x86_64.map miss \
  xcrun=/usr/bin/xcrun:$D/usr/bin/xcodebuild:$X/Developer/usr/lib/libxcodebuildLoader.dylib \
  compilers=$TC/clang:$TC/swift-frontend:$TC/swift-driver:$TC/ld:$TC/libtool:$TC/actool:$D/usr/bin/actool:$TC/dsymutil \
  tools=$D/usr/bin simulator=$CS xcodelib=$X/SharedFrameworks:$X/Frameworks plugins=$X/PlugIns
wc -l miss-*.txt; for g in xcrun compilers simulator; do echo "== $g"; cat miss-$g.txt; done
echo "== all, frameworks only"; cat miss-*.txt | cut -f1 | sort -u > miss-all.txt; wc -l miss-all.txt
sed -nE 's#^(/.*/([^/]+)\.framework)/.*#\1#p' miss-all.txt | sort -u | tr '\n' ' ' | sed 's#/System/Library/##g'
echo; echo "== in recovery's cache but not in the host's"
sed -n '/^\//p' /tmp/rec/System/Library/dyld/dyld_shared_cache_x86_64.map | sort -u > rec-libs.txt
dyld_info -all_dyld_cache -linked_dylibs 2>/dev/null | sed -nE 's#^(/[^[]*) \[.*#\1#p' | sort -u > host-libs.txt; wc -l rec-libs.txt host-libs.txt
comm -23 rec-libs.txt host-libs.txt | while read l; do [ -e "$l" ] && echo "$l (on disk)" || echo "$l"; done
hdiutil detach /tmp/rec
