#!/usr/bin/env python3
"""fits.py BUILD: does the VM kernel on this build's disk make the calls that our loader knows from macOS 12, and which virtio devices has the build drivers for?"""
import plistlib, struct, sys
from look import volume

e, im, v = volume(sys.argv[1])
b = v.open("/System/Library/Kernels/kernel.release.vmapple")
w = struct.unpack("<%dI" % (len(b) // 4), b[:len(b) & ~3])
calls = {}
for i, x in enumerate(w):
    if x == 0xD4000002:
        low = high = None
        for y in reversed(w[max(0, i - 12):i]):
            if y & 0xFFE0001F == 0xF2A00000 and high is None:
                high = y >> 5 & 0xFFFF
            elif y & 0xFFE0001F in (0xD2800000, 0xF2800000) and low is None:
                low = y >> 5 & 0xFFFF
            elif y & 0xFFE0001F == 0xD2A00000 and high is None:
                high = y >> 5 & 0xFFFF
        k = ("%04x%04x" % (high or 0, low or 0), "waits on failure" if w[i + 1] == 0xB5000000 else "")
        calls[k] = calls.get(k, 0) + 1
print("##", e["version"], e["build"], "calls out of the VM", sorted(calls.items()))
i = plistlib.loads(v.open("/System/Library/Extensions/AppleVirtIO.kext/Contents/Info.plist"))
print("virtio", sorted(k for k, x in i["IOKitPersonalities"].items() if "IOVirtIOPrimaryMatch" in x))
