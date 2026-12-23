#!/usr/bin/env python3
"""kextplists.py DIR: Info.plists for the kexts whose executable is in Apple's
combo updates but whose Info.plist isn't, because it never changed."""
import os, plistlib, sys

KPI = {"com.apple.kpi.%s" % k: "8.0.0" for k in ("bsd", "iokit", "libkern", "mach", "unsupported")}
KEXTS = {
    "IOACPIFamily": {
        "CFBundleIdentifier": "com.apple.iokit.IOACPIFamily", "CFBundleVersion": "1.3.0",
        "OSBundleCompatibleVersion": "1.0.0d1", "IOKitPersonalities": {}, "OSBundleRequired": "Root"},
    "AppleAPIC": {
        "CFBundleIdentifier": "com.apple.driver.AppleAPIC", "CFBundleVersion": "1.4", "OSBundleRequired": "Root",
        "IOKitPersonalities": {"IOAPIC": {
            "CFBundleIdentifier": "com.apple.driver.AppleAPIC", "IOClass": "AppleAPICInterruptController",
            "IONameMatch": "io-apic", "IOProviderClass": "IOPlatformDevice"}}},
}
for name, extra in KEXTS.items():
    p = {"CFBundleExecutable": name, "CFBundleName": name, "CFBundlePackageType": "KEXT",
         "CFBundleInfoDictionaryVersion": "6.0", "CFBundleSignature": "????",
         "CFBundleShortVersionString": extra["CFBundleVersion"], "OSBundleLibraries": KPI}
    p.update(extra)
    d = os.path.join(sys.argv[1], name + ".kext", "Contents")
    os.makedirs(d, exist_ok=True)
    plistlib.dump(p, open(os.path.join(d, "Info.plist"), "wb"))
