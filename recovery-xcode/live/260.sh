#now
cd "$OUT"; $GITHUB_WORKSPACE/recovery-xcode/tools/gsh.py -t 20 'date; tail -3 /tmp/device.txt | cut -c1-200; ps axo pid,stat,%cpu,time,command | grep AssetCatalogS | grep -v grep | cut -c1-60'
clang -O2 -o epttouch $GITHUB_WORKSPACE/recovery-xcode/tools/epttouch.c -framework Hypervisor 2>&1 | grep -E "error|warning: imp" | head; codesign -f -s - --entitlements "$VMM/tools/hv.entitlements" epttouch
for m in plain prefault wire super; do for h in run until; do perl -e 'alarm 60; exec @ARGV' ./epttouch $m $h 128; done; done
