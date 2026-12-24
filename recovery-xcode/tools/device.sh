#!/bin/bash
# device.sh: on this Mac, make an iPhone Simulator, let iOS finish its long
# first start, shut it down and pack it as $OUT/device.tar for a VM.
cd "$OUT" || exit 1
id=$(xcrun simctl create uvm-iphone com.apple.CoreSimulator.SimDeviceType.iPhone-16 com.apple.CoreSimulator.SimRuntime.iOS-18-5)
t=$SECONDS; xcrun simctl boot "$id"; xcrun simctl bootstatus "$id" > device.txt 2>&1
echo "first start on this Mac: $((SECONDS - t)) s"; tail -3 device.txt
xcrun simctl shutdown "$id"; echo "$id" > device.id
tar -C ~/Library/Developer/CoreSimulator/Devices -cf device.tar "$id"; ls -la device.tar
