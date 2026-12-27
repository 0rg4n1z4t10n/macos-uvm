#!/usr/bin/env python3
"""names.py BUILD: in a build's system disk, the kernels there, the processors that each driver for a virtual Mac is built for and the devices that it waits for, and every name of a virtual Mac in the programs and settings that could know one."""
import plistlib, re, struct, sys, time
from apfs import Cache
from look import slices, volume

NAME = re.compile(rb"[ -~]*(?:vma[12_]|vma[12]?(?:macos)?ap\b|vmapple|virtualmac|avpbooter|avpsep|applevirtualplatform|vmac\d|vmm-x86|vmm-arm|vmacos)[ -~]*", re.I)
WIDE = re.compile(rb"(?:[ -~]\0){0,40}(?:v\0m\0a\0(?:[12]\0|a\0p\0)|V\0i\0r\0t\0u\0a\0l\0M\0a\0c\0)(?:[ -~]\0){0,40}", re.I)
DRIVERS = ["AppleARMGIC", "AppleVirtIO", "AppleVirtIOStorage", "AppleVirtualPlatform", "AppleParavirtGPU", "AppleParavirtGPUIOGPUFamily", "AppleParavirtIOSurface", "AppleVirtualGraphics", "AppleVirtualMCA", "AppleARMPL011", "AppleARMPL031", "AppleARMPL061", "AppleARMPL080",
           "ApplePL050", "AppleARMPSCI", "AppleARMPlatform", "AppleVMApple", "AppleVMApplePCIE", "AppleGenericPCIE", "AppleSyntheticGameController", "IOPCIFamily", "AppleQEMUPvpanic", "AppleARMPMU", "ApplePVPanic"]
PLACES = ["/System/Library/Frameworks/Virtualization.framework", "/System/Library/Frameworks/Hypervisor.framework", "/System/Library/Frameworks/ParavirtualizedGraphics.framework", "/System/Library/PrivateFrameworks/MobileDevice.framework", "/System/Library/CoreServices/CoreTypes.bundle/Contents/Info.plist",
          "/System/Library/CoreServices/CoreTypes.bundle/Contents/Library", "/System/Library/CoreServices/PlatformSupport.plist", "/System/Library/CoreServices/Software Update.app", "/System/Library/PrivateFrameworks/SoftwareUpdate.framework", "/System/Library/PrivateFrameworks/OSPersonalization.framework",
          "/System/Library/PrivateFrameworks/BridgeOSInstall.framework", "/System/Library/PrivateFrameworks/BridgeOSSoftwareUpdate.framework", "/System/Library/PrivateFrameworks/OSInstallerSetup.framework", "/System/Library/PrivateFrameworks/ServerInformation.framework", "/System/Library/PrivateFrameworks/Install.framework",
          "/System/Library/PrivateFrameworks/AuthKit.framework", "/System/Library/PrivateFrameworks/SPSupport.framework", "/System/Library/PrivateFrameworks/BootPolicy.framework", "/System/Library/PrivateFrameworks/PackageKit.framework", "/usr/standalone/update", "/usr/standalone/firmware", "/usr/standalone/i386",
          "/usr/bin/bputil", "/usr/bin/kmutil", "/usr/bin/bless", "/usr/sbin/bless", "/usr/sbin/nvram", "/usr/sbin/bootpolicy", "/usr/sbin/system_profiler", "/usr/sbin/softwareupdate", "/usr/libexec/restoreserviced", "/usr/libexec/kernelmanagerd", "/usr/libexec/bootability", "/usr/libexec/seputil", "/usr/libexec/sysdiagnosed", "/System/Library/Templates"]
CACHED = re.compile(r"Virtualization|Hypervisor|Paravirt|MobileDevice|OSPersonal|BootPolicy|APTicket|libimg4|libMobileGestalt|libauthinstall|AuthInstall|SoftwareUpdate|OSInstaller|ServerInformation|SPSupport|InstallerDiagnostics|MobileActivation|libsysdiagnose|SystemMigration|Restore|libamsupport|BridgeOS|Firmware|libkmutil|KernelManagement|libsystem_featureflags|DeviceIdentity|RemoteServiceDiscovery|ANECompiler|AppleNeuralEngine|Metal\.framework|IOKit\.framework")


def report(where, b, seen):
    found = {m.group().strip().decode()[:160] for m in NAME.finditer(b)} | {"UTF-16: " + m.group().replace(b"\0", b"").decode() for m in WIDE.finditer(b)}
    for f in sorted(found - seen):
        seen.add(f)
        print("  ", where, "|", f)


t = time.time()
e, im, v = volume(sys.argv[1])
print("##", e["version"], e["build"], v.name)
print("kernels", {n: v.size(i) for n, (i, k) in v.dir(v.find("/System/Library/Kernels")[0]).items() if k == 8})
exts = v.dir(v.find("/System/Library/Extensions")[0])
print("drivers by name", sorted(n for n in exts if re.search(r"virt|vmapple|gic|psci|pl0\d\d|pvpanic|genericpcie|vsock|pmgr|avp", n, re.I)))
for n in DRIVERS:
    p = "/System/Library/Extensions/%s.kext/Contents/" % n
    if n + ".kext" not in exts:
        continue
    try:
        b = v.open(p + "MacOS/" + n)
        i = plistlib.loads(v.open(p + "Info.plist"))
        waits = {k: {a: x[a] for a in ("IONameMatch", "IOPropertyMatch", "IOPCIMatch", "IOPCIPrimaryMatch", "IOVirtIOPrimaryMatch", "IOProviderClass") if a in x} for k, x in i.get("IOKitPersonalities", {}).items()}
        print("driver", n, len(b), slices(b) or b[:8].hex(), i.get("CFBundleVersion"), waits, "only", {k: x for k, x in i.items() if "Personalities_" in k or "Libraries_" in k and 0})
        report(n, b, set())
    except (FileNotFoundError, KeyError) as x:
        print("driver", n, repr(x))
for f in PLACES:
    seen = set()
    try:
        oid, kind = v.find(f)
    except FileNotFoundError:
        continue
    for p, o, k in (v.walk(f) if kind == 4 else [(f, oid, 8)]):
        if k == 8 and "/_CodeSignature/" not in p and ".lproj/" not in p and v.size(o) < 60 << 20 and im.read < 1500 << 20:
            report(p, v.content(o), seen)
for arch in ("arm64e", "x86_64"):
    for folder in ("/System/Library/dyld/", "/System/Cryptexes/OS/System/Library/dyld/"):
        try:
            c = Cache(v, folder + "dyld_shared_cache_" + arch)
        except (FileNotFoundError, KeyError, StopIteration):
            continue
        for p in sorted(c.images):
            if CACHED.search(p):
                try:
                    report(arch + " " + p, c.text(p), set())
                except Exception as x:
                    print("  ", arch, p, repr(x)[:80])
print("read", im.read >> 20, "MB", round(time.time() - t), "s")
