# Why our kernel stops in AppleRTC: which function, what it calls, and which kernel classes have another layout than Apple's.
cd "$OUT"; . ./kdkroot.txt
K="$GITHUB_WORKSPACE/vmm/kernel"; ours=xnu-work/variants/stock/obj-lto0/RELEASE_X86_64/kernel apples="$KDKROOT/System/Library/Kernels/kernel"
rtc=$(find "$KDKROOT/System/Library/Extensions" -path '*AppleRTC.kext*' -type f -name AppleRTC | head -1)
xcrun python3 "$K/panicsym.py" log/serial-own-loaded.log "$ours" "$rtc"
echo "-- symbols AppleRTC takes from the kernel"; xcrun nm -u -arch x86_64 "$rtc" | xcrun c++filt | grep -v "OSMetaClass\|IOService::\|OSObject::\|IORegistryEntry::" | head -70
time PYTHONPATH=$(xcrun lldb -P) xcrun python3 "$K/cmp-types.py" "$ours" "$apples" > log/cmp-types.txt 2>&1; head -60 log/cmp-types.txt; tail -1 log/cmp-types.txt
for k in apple loaded minimal; do echo "== $k.kc"; python3 "$K/kcplist.py" kc/$k.kc tmpfs BSDKextStarter | cut -c1-1500; done
