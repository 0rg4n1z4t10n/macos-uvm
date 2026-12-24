# AppleEFINVRAM starts and finishes (039), yet IOPlatformUUID still isn't published: disassemble Apple's
# IOPlatformExpertDevice::generatePlatformUUID and IOPlatformExpert::registerNVRAMController.
cd "$OUT"
k=$(find kdk/x -path "*System/Library/Kernels/kernel" -type f | head -1)
lldb -b -o "target create $k" -o "disassemble -n 'IOPlatformExpertDevice::generatePlatformUUID()'" -o "disassemble -n 'IOPlatformExpert::registerNVRAMController(IONVRAMController*)'" -o "disassemble -n 'IOPlatformExpert::publishPlatformUUIDAndSerial()'" 2>&1 | grep -E "call|lea .*;|cmp|test|j[a-z]+ " | grep -v "^warning" | head -160
