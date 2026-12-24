#!/usr/bin/env python3
"""Build an OpenCore EFI folder for fast, logged macOS guest boots.

Usage: mkopencore.py SRC_OPENCORE_DIR OUT_DIR [--kexts Lilu,VirtualSMC] [--boot-args "..."]

SRC is an OpenCore tree with EFI/ and config.plist (for example OSX-KVM's).
The config is changed so that the guest boots straight away and logs:
no picker, no timeout, verbose kernel log on the first serial port, only kexts
and drivers that are present (and, with --kexts, only those named).

--minimal is a separate, smaller config for one fixed uvm-vmm guest: OpenRuntime
as the only driver, no kexts, no kernel patches, no ACPI tables, no device
properties, no logs, no input or timer hooks. It needs UVM_VMM_SMC=1 (the VMM's
own SMC) and the core's -w. Unless something asks for a kernel change, it also
turns on --leave-kc.

--leave-kc makes a stock OpenCore open the kernel collection without reading it.
OpenCore otherwise loads the whole file on every open, whatever the config says.
It gives up, and hands boot.efi the real file, when the kexts to inject need more
than 256 MiB (KcGetSegmentFixupChainsSize), so this adds one tiny kext that claims
more. Nothing is injected or patched then.
"""
import argparse, os, plistlib, shutil, struct

QUIET_BOOTER = "log-level=0 serial=0 console=0 boot-save-log=0"

ap = argparse.ArgumentParser()
ap.add_argument("src")
ap.add_argument("out")
ap.add_argument("--minimal", action="store_true", help="the smallest config that boots a uvm-vmm guest (see above)")
ap.add_argument("--leave-kc", action=argparse.BooleanOptionalAction, default=None,
                help="keep OpenCore from reading the kernel collection (default: on with --minimal)")
ap.add_argument("--booter-cfg", default=None,
                help='boot.efi\'s own settings, NVRAM bootercfg, hex values (--minimal: "%s"); e.g. kc-read-size=0x400000' % QUIET_BOOTER)
ap.add_argument("--keep-ec", action="store_true", help="--minimal: keep SSDT-EC.aml")
ap.add_argument("--no-connect", action="store_true",
                help="--minimal: UEFI.ConnectDrivers off, for firmware that has already connected the boot disk")
ap.add_argument("--no-bootstrap", action="store_true",
                help="make OpenCore.efi itself EFI/BOOT/BOOTx64.efi, with its files beside it, so BOOTx64.efi has nothing to load")
ap.add_argument("--kexts", default=None, help="default Lilu,VirtualSMC; none with --minimal")
ap.add_argument("--boot-args", default="-v keepsyms=1 debug=0x100 serial=3 msgbuf=1048576")
ap.add_argument("--log", default=None, help="default serial, none with --minimal; any of serial, file, screen, comma-separated")
ap.add_argument("--scan-policy", type=lambda v: int(v, 0), default=0x101,
                help="OpenCore ScanPolicy; default APFS only, so the OpenCore disk itself is never the default entry")
ap.add_argument("--product", default=None, help="SMBIOS SystemProductName")
ap.add_argument("--extra-boot-args", default="", help="appended to --boot-args")
ap.add_argument("--dummy-pm", action="store_true",
                help="Kernel.Emulate.DummyPowerManagement (no CPU power-management MSRs)")
ap.add_argument("--quirk", action="append", default=[], metavar="NAME",
                help="turn on a Kernel.Quirks entry, e.g. AppleXcpmCfgLock (repeatable)")
ap.add_argument("--text-renderer", default=None,
                help="UEFI.Output.TextRenderer, e.g. SystemText when the VM has no GOP")
ap.add_argument("--kernel-ret", action="append", default=[], metavar="SYMBOL",
                help="patch the kernel so SYMBOL returns at once (repeatable), e.g. _initialize_screen")
ap.add_argument("--memory-mb", type=int, default=0,
                help="describe this much RAM in SMBIOS (PlatformInfo.CustomMemory): boot.efi passes it to XNU as PhysicalMemorySize")
ap.add_argument("--memory-template", action="store_true",
                help="CustomMemory with placeholder sizes (Size 999999, MaxCapacity 99999999999999) that uvm-vmm patches in the FAT image")
ap.add_argument("--cpus", type=int, default=0,
                help="add an SSDT with ACPI Processor objects for N CPUs (bhyve's DSDT has none; macOS needs them)")
ap.add_argument("--kernel-replace", action="append", default=[], metavar="FIND:REPLACE",
                help="patch every occurrence of hex bytes FIND in the kernel with REPLACE (same length)")
ap.add_argument("--own-net-entitlement", metavar="KEY",
                help="IONetworkingFamily lets programs with this entitlement name network interfaces, not those with Apple's")
ap.add_argument("--csr", type=lambda v: int(v, 0), default=None,
                help="csr-active-config (SIP flags), e.g. 0xFEF to turn SIP off")
ap.add_argument("--apfs-driver", metavar="FILE",
                help="load this APFS driver instead of the one in the container, for containers that have none")
a = ap.parse_args()
if a.kexts is None:
    a.kexts = "" if a.minimal or a.leave_kc else "Lilu,VirtualSMC"
if a.log is None:
    a.log = "" if a.minimal else "serial"
if a.booter_cfg is None and a.minimal and not a.log:
    a.booter_cfg = QUIET_BOOTER
if a.booter_cfg:
    a.booter_cfg = a.booter_cfg.replace(",", " ")
kernel_changes = bool(a.kexts or a.dummy_pm or a.quirk or a.kernel_ret or a.kernel_replace)
if a.leave_kc is None:
    a.leave_kc = a.minimal and not kernel_changes
if a.leave_kc and kernel_changes:
    ap.error("--leave-kc drops every kext, kernel patch and quirk")

efi = os.path.join(a.out, "EFI")
if os.path.exists(a.out):
    shutil.rmtree(a.out)
shutil.copytree(os.path.join(a.src, "EFI"), efi)
cfg = plistlib.load(open(os.path.join(a.src, "config.plist"), "rb"))
oc = os.path.join(efi, "OC")

def minimise(cfg):
    """Turn off everything one fixed uvm-vmm guest has no use for."""
    if not a.keep_ec:
        cfg["ACPI"]["Add"] = []
    cfg["ACPI"]["Delete"] = []
    cfg["ACPI"]["Patch"] = []
    cfg["Booter"]["MmioWhitelist"] = []
    cfg["Booter"]["Patch"] = []
    for q, v in cfg["Booter"]["Quirks"].items():
        cfg["Booter"]["Quirks"][q] = (q in ("AvoidRuntimeDefrag", "EnableWriteUnprotector")
                                      if isinstance(v, bool) else -1 if q == "ResizeAppleGpuBars" else 0)
    cfg["DeviceProperties"]["Add"] = {}
    k = cfg["Kernel"]
    k["Block"], k["Force"], k["Patch"] = [], [], []
    if not a.kexts:
        k["Add"] = []
    k["Emulate"]["DummyPowerManagement"] = False
    for q, v in k["Quirks"].items():
        k["Quirks"][q] = (q == "DisableLinkeditJettison" and "Lilu" in a.kexts) if isinstance(v, bool) else -1
    k["Scheme"].update({"CustomKernel": False, "FuzzyMatch": False, "KernelArch": "x86_64"})
    m = cfg["Misc"]
    m["BlessOverride"], m["Entries"], m["Tools"] = [], [], []
    m["Boot"].update({"PickerAttributes": 0, "PickerAudioAssist": False, "LauncherOption": "Disabled"})
    m["Debug"].update({"ApplePanic": False, "SysReport": False, "DisplayDelay": 0})
    m["Security"].update({"DmgLoading": "Disabled", "ExposeSensitiveData": 0, "AllowSetDefault": False})
    nv = cfg["NVRAM"]
    nv["Add"] = {APPLE_BOOT_GUID: {"run-efi-updater": "No"}}
    nv["Delete"] = {}
    nv["LegacySchema"] = {}
    u = cfg["UEFI"]
    u["Drivers"] = [d for d in u["Drivers"] if (d["Path"] if isinstance(d, dict) else d) == "OpenRuntime.efi"]
    assert u["Drivers"], "OpenRuntime.efi is not in the source config"
    u["ConnectDrivers"] = not a.no_connect
    u["ReservedMemory"], u["Unload"] = [], []
    u["AppleInput"].update({"AppleEvent": "OEM", "GraphicsInputMirroring": False})
    u["Audio"].update({"AudioSupport": False, "PlayChime": "Disabled"})
    # A TimerResolution makes the firmware's tick (and its exits) twice as frequent.
    u["Input"].update({"KeySupport": False, "PointerSupport": False, "TimerResolution": 0})
    u["Output"].update({"UIScale": -1, "TextRenderer": "SystemText"})
    for q in u["ProtocolOverrides"]:
        u["ProtocolOverrides"][q] = False
    for q, v in u["Quirks"].items():
        u["Quirks"][q] = (q == "RequestBootVarRouting") if isinstance(v, bool) else (-1 if q == "ResizeGpuBars" else 0)


APPLE_BOOT_GUID = "7C436110-AB2A-4BBB-A880-FE41995C9F82"
if a.minimal:
    minimise(cfg)

wanted = {k.strip() for k in a.kexts.split(",") if k.strip()}
for k in cfg["Kernel"]["Add"]:
    top = k["BundlePath"].split("/")[0]
    present = os.path.exists(os.path.join(oc, "Kexts", k["BundlePath"]))
    k["Enabled"] = present and top[:-5] in wanted
print("kexts:", [k["BundlePath"] for k in cfg["Kernel"]["Add"] if k["Enabled"]])

drv = []
for d in cfg["UEFI"]["Drivers"]:
    path = d["Path"] if isinstance(d, dict) else d
    keep = os.path.exists(os.path.join(oc, "Drivers", path)) and path not in ("OpenCanopy.efi",)
    if isinstance(d, dict):
        d["Enabled"] = keep
        drv.append(d)
    elif keep:
        drv.append(d)
if a.apfs_driver:
    shutil.copy(a.apfs_driver, os.path.join(oc, "Drivers", "apfs.efi"))
    entry = {"Arguments": "", "Comment": "", "Enabled": True, "LoadEarly": False, "Path": "apfs.efi"}
    drv.insert(0, entry if not drv or isinstance(drv[0], dict) else "apfs.efi")
    cfg["UEFI"]["APFS"]["EnableJumpstart"] = False
cfg["UEFI"]["Drivers"] = drv
for t in cfg["Misc"].get("Tools", []):
    t["Enabled"] = False
for e in cfg["ACPI"].get("Add", []):
    e["Enabled"] = e["Enabled"] and os.path.exists(os.path.join(oc, "ACPI", e["Path"]))

boot = cfg["Misc"]["Boot"]
boot.update({"Timeout": 0, "ShowPicker": False, "PickerMode": "Builtin", "PollAppleHotKeys": False,
             "TakeoffDelay": 0})
# Log OpenCore and boot.efi to the serial port too (Target: 0x01 on, 0x08 serial, 0x40 file on the ESP).
target = 0x01 | (0x02 if "screen" in a.log else 0) | (0x08 if "serial" in a.log else 0) | (0x40 if "file" in a.log else 0)
cfg["Misc"]["Debug"].update({"Target": target, "DisplayLevel": 0x80000042, "AppleDebug": True})
cfg["Misc"].setdefault("Serial", {})["Init"] = True
if a.minimal and not a.log:
    cfg["Misc"]["Debug"].update({"Target": 0, "DisplayLevel": 0, "AppleDebug": False})
    cfg["Misc"]["Serial"]["Init"] = False
nv = cfg["NVRAM"]
guid = APPLE_BOOT_GUID
nv["Add"][guid]["boot-args"] = (a.boot_args + " " + a.extra_boot_args).strip()
nv["Delete"].setdefault(guid, [])
if "boot-args" not in nv["Delete"][guid]:
    nv["Delete"][guid].append("boot-args")
if a.csr is not None:
    nv["Add"][guid]["csr-active-config"] = a.csr.to_bytes(4, "little")
    if "csr-active-config" not in nv["Delete"][guid]:
        nv["Delete"][guid].append("csr-active-config")
if a.booter_cfg:
    nv["Add"][guid]["bootercfg"] = a.booter_cfg
    nv["Delete"][guid].append("bootercfg")
cfg["Misc"]["Security"]["SecureBootModel"] = "Disabled"
cfg["Misc"]["Security"]["ScanPolicy"] = a.scan_policy
generic = cfg["PlatformInfo"]["Generic"]
if not generic["SystemUUID"].strip("0-"):
    # "OEM": the VMM's own (the core's -U), so every VM has one and it isn't zero.
    generic["SystemUUID"] = "OEM"
if a.product:
    cfg["PlatformInfo"]["Generic"]["SystemProductName"] = a.product
if a.dummy_pm:
    cfg["Kernel"]["Emulate"]["DummyPowerManagement"] = True
for q in a.quirk:
    cfg["Kernel"]["Quirks"][q] = True
def aml_pkglen(n):
    # PkgLength covers itself: pick the encoding size first.
    for size in (1, 2, 3, 4):
        total = n + size
        if size == 1 and total < 0x40:
            return bytes([total])
        if size > 1 and total < (1 << (4 + 8 * (size - 1))):
            out = [((size - 1) << 6) | (total & 0x0F)]
            total >>= 4
            for _ in range(size - 1):
                out.append(total & 0xFF); total >>= 8
            return bytes(out)
    raise ValueError(n)

def ssdt_cpus(n):
    procs = b""
    for i in range(n):
        body = ("CP%02X" % i).encode() + bytes([i]) + b"\0\0\0\0" + b"\0"
        procs += b"\x5b\x83" + aml_pkglen(len(body)) + body
    scope_body = b"\\_SB_" + procs
    scope = b"\x10" + aml_pkglen(len(scope_body)) + scope_body
    hdr = bytearray(b"SSDT" + (36 + len(scope)).to_bytes(4, "little") + b"\x02\x00" +
                    b"UVM   " + b"UVMCPUS " + (1).to_bytes(4, "little") + b"UVM " + (1).to_bytes(4, "little"))
    t = hdr + scope
    t[9] = (-sum(t)) & 0xFF
    return bytes(t)

if a.cpus:
    open(os.path.join(oc, "ACPI", "SSDT-UVMCPU.aml"), "wb").write(ssdt_cpus(a.cpus))
    cfg["ACPI"].setdefault("Add", []).append(
        {"Comment": "uvm: Processor objects for %d CPUs" % a.cpus, "Enabled": True, "Path": "SSDT-UVMCPU.aml"})
if a.memory_template:
    a.memory_mb = 999999
if a.memory_mb:
    pi = cfg["PlatformInfo"]
    pi["CustomMemory"] = True
    pi["UpdateSMBIOS"] = True
    pi["Memory"] = {
        "DataWidth": 64, "ErrorCorrection": 3, "FormFactor": 9,
        "MaxCapacity": 99999999999999 if a.memory_template else a.memory_mb << 20,
        "TotalWidth": 64, "Type": 26, "TypeDetail": 128,
        "Devices": [{"AssetTag": "", "BankLocator": "BANK 0", "DeviceLocator": "DIMM 0",
                     "Manufacturer": "uvm", "PartNumber": "uvm-ram", "SerialNumber": "0",
                     "Size": a.memory_mb, "Speed": 2666}]}
if a.text_renderer:
    cfg["UEFI"].setdefault("Output", {})["TextRenderer"] = a.text_renderer
for fr in a.kernel_replace:
    f, r = (bytes.fromhex(x) for x in fr.split(":"))
    assert len(f) == len(r), fr
    cfg["Kernel"].setdefault("Patch", []).append({
        "Arch": "x86_64", "Base": "", "Comment": "uvm: %s -> %s" % (f.hex(), r.hex()), "Count": 0,
        "Enabled": True, "Find": f, "Identifier": "kernel", "Limit": 0, "Mask": b"",
        "MaxKernel": "", "MinKernel": "", "Replace": r, "ReplaceMask": b"", "Skip": 0})
if a.own_net_entitlement:
    f, r = b"com.apple.networking.ionetworkstack.user-client", a.own_net_entitlement.encode()
    assert len(r) <= len(f)
    r = r.ljust(len(f), b"\0")
    cfg["Kernel"].setdefault("Patch", []).append({
        "Arch": "x86_64", "Base": "", "Comment": "uvm: our entitlement to name network interfaces", "Count": 0,
        "Enabled": True, "Find": f, "Identifier": "com.apple.iokit.IONetworkingFamily", "Limit": 0, "Mask": b"",
        "MaxKernel": "", "MinKernel": "", "Replace": r, "ReplaceMask": b"", "Skip": 0})
for sym in a.kernel_ret:
    # Empty Find: OpenCore patches at the symbol itself. C3 = ret.
    cfg["Kernel"].setdefault("Patch", []).append({
        "Arch": "x86_64", "Base": sym, "Comment": "uvm: %s returns at once" % sym, "Count": 1,
        "Enabled": True, "Find": b"", "Identifier": "kernel", "Limit": 0, "Mask": b"",
        "MaxKernel": "", "MinKernel": "", "Replace": b"\xc3", "ReplaceMask": b"", "Skip": 0})
if a.leave_kc:
    # A 64-bit kext Mach-O: just its header, in a segment of 256 MiB + 4 KiB.
    seg = struct.pack("<II16sQQQQiiII", 0x19, 72, b"__TEXT", 0, 0x10001000, 0, 32 + 72, 5, 5, 0, 0)
    macho = struct.pack("<IIIIIIII", 0xFEEDFACF, 0x01000007, 3, 11, 1, len(seg), 1, 0) + seg
    contents = os.path.join(oc, "Kexts", "LeaveKC.kext", "Contents")
    os.makedirs(os.path.join(contents, "MacOS"))
    open(os.path.join(contents, "MacOS", "LeaveKC"), "wb").write(macho)
    plistlib.dump({"CFBundleIdentifier": "com.github.uvm.LeaveKC", "CFBundleExecutable": "LeaveKC",
                   "CFBundleName": "LeaveKC", "CFBundlePackageType": "KEXT", "CFBundleVersion": "1.0.0",
                   "CFBundleShortVersionString": "1.0.0", "OSBundleRequired": "Root"},
                  open(os.path.join(contents, "Info.plist"), "wb"))
    cfg["Kernel"]["Add"] = [{
        "Arch": "x86_64", "BundlePath": "LeaveKC.kext", "Comment": "uvm: keeps OpenCore from reading the KC",
        "Enabled": True, "ExecutablePath": "Contents/MacOS/LeaveKC", "MaxKernel": "", "MinKernel": "",
        "PlistPath": "Contents/Info.plist"}]
if a.minimal:
    used = {"Drivers": {"OpenRuntime.efi"}, "Kexts": {k["BundlePath"].split("/")[0] for k in cfg["Kernel"]["Add"] if k["Enabled"]},
            "ACPI": {t["Path"] for t in cfg["ACPI"]["Add"] if t["Enabled"]}, "Tools": set(), "Resources": set()}
    for folder, keep in used.items():
        top = os.path.join(oc, folder)
        for name in os.listdir(top) if os.path.isdir(top) else []:
            if name not in keep:
                path = os.path.join(top, name)
                shutil.rmtree(path) if os.path.isdir(path) else os.remove(path)
print("minimal:", a.minimal, "| leaves the KC alone:", a.leave_kc, "| bootercfg:", a.booter_cfg)
print("boot-args:", nv["Add"][guid]["boot-args"], "| dummy-pm:", a.dummy_pm, "| quirks:", a.quirk, "| text:", a.text_renderer, "| ret:", a.kernel_ret)
plistlib.dump(cfg, open(os.path.join(oc, "config.plist"), "wb"))
if a.no_bootstrap:
    boot_dir = os.path.join(efi, "BOOT")
    shutil.rmtree(boot_dir)
    os.rename(oc, boot_dir)
    os.rename(os.path.join(boot_dir, "OpenCore.efi"), os.path.join(boot_dir, "BOOTx64.efi"))
