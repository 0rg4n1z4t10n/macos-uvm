# 028: Apple's kernel (not the public source) waits in bootstrapPublishPlatformData, called from the
# KLD bootstrap's destructor, in IOService::waitForService. Which service? Disassemble it from the KDK.
cd "$OUT"
k=$(find kdk/x -path "*System/Library/Kernels/kernel" -type f | head -1)
lldb -b -o "target create $k" -o "disassemble -n bootstrapPublishPlatformData" -o "disassemble -n _GLOBAL__D_a" 2>&1 | grep -v "^warning\|command script\|settings set\|^$" | head -150
