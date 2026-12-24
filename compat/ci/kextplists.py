#!/usr/bin/env python3
"""kextplists.py DIR DARWIN EXTENSIONS: Info.plists for the kexts whose executable is in Apple's
combo updates but whose Info.plist isn't, because it never changed. The copyright
line, which the kernel asks for, comes from the ACPI driver beside them."""
import os, plistlib, sys

DARWIN = int(sys.argv[2])
KPI = {"com.apple.kpi.%s" % k: "8.0.0" for k in ("bsd", "iokit", "libkern", "mach", "unsupported")}
ACPI = dict(KPI, **{"com.apple.kpi.private": "8.0.0"}) if DARWIN >= 10 else {
    "com.apple.kernel.%s" % k: "1.1" for k in ("bsd", "iokit", "libkern", "mach")}
KEXTS = {
    "IOACPIFamily": {
        "CFBundleIdentifier": "com.apple.iokit.IOACPIFamily", "CFBundleVersion": "1.3.0",
        "OSBundleCompatibleVersion": "1.0.0d1", "IOKitPersonalities": {}, "OSBundleRequired": "Root",
        "OSBundleLibraries": ACPI},
    "AppleAPIC": {
        "CFBundleIdentifier": "com.apple.driver.AppleAPIC", "CFBundleVersion": "1.4", "OSBundleRequired": "Root",
        "IOKitPersonalities": {"IOAPIC": {
            "CFBundleIdentifier": "com.apple.driver.AppleAPIC", "IOClass": "AppleAPICInterruptController",
            "IONameMatch": "io-apic", "IOProviderClass": "IOPlatformDevice"}}},
}
acpi = plistlib.load(open(os.path.join(sys.argv[3], "AppleACPIPlatform.kext/Contents/Info.plist"), "rb"))
APPLE = {k: acpi[k] for k in ("CFBundleGetInfoString", "NSHumanReadableCopyright") if k in acpi}
for name, extra in KEXTS.items():
    p = {"CFBundleExecutable": name, "CFBundleName": name, "CFBundlePackageType": "KEXT",
         "CFBundleInfoDictionaryVersion": "6.0", "CFBundleSignature": "????",
         "CFBundleShortVersionString": extra["CFBundleVersion"], "OSBundleLibraries": KPI}
    p.update(APPLE)
    p.update(extra)
    d = os.path.join(sys.argv[1], name + ".kext", "Contents")
    os.makedirs(d, exist_ok=True)
    plistlib.dump(p, open(os.path.join(d, "Info.plist"), "wb"))
