#!/usr/bin/env python3
"""Build an OpenCore EFI folder for fast, logged macOS guest boots.

Usage: mkopencore.py SRC_OPENCORE_DIR OUT_DIR [--kexts Lilu,VirtualSMC] [--boot-args "..."]

SRC is an OpenCore tree with EFI/ and config.plist (for example OSX-KVM's).
The config is changed so that the guest boots straight away and logs:
no picker, no timeout, verbose kernel log on the first serial port, only kexts
and drivers that are present (and, with --kexts, only those named).
"""
import argparse, os, plistlib, shutil

ap = argparse.ArgumentParser()
ap.add_argument("src")
ap.add_argument("out")
ap.add_argument("--kexts", default="Lilu,VirtualSMC")
ap.add_argument("--boot-args", default="-v keepsyms=1 debug=0x100 serial=3 msgbuf=1048576")
ap.add_argument("--log", default="serial", help="any of serial, file, screen, comma-separated")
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

efi = os.path.join(a.out, "EFI")
if os.path.exists(a.out):
    shutil.rmtree(a.out)
shutil.copytree(os.path.join(a.src, "EFI"), efi)
cfg = plistlib.load(open(os.path.join(a.src, "config.plist"), "rb"))
oc = os.path.join(efi, "OC")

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
nv = cfg["NVRAM"]
guid = "7C436110-AB2A-4BBB-A880-FE41995C9F82"
nv["Add"][guid]["boot-args"] = (a.boot_args + " " + a.extra_boot_args).strip()
nv["Delete"].setdefault(guid, [])
if "boot-args" not in nv["Delete"][guid]:
    nv["Delete"][guid].append("boot-args")
if a.csr is not None:
    nv["Add"][guid]["csr-active-config"] = a.csr.to_bytes(4, "little")
    if "csr-active-config" not in nv["Delete"][guid]:
        nv["Delete"][guid].append("csr-active-config")
cfg["Misc"]["Security"]["SecureBootModel"] = "Disabled"
cfg["Misc"]["Security"]["ScanPolicy"] = a.scan_policy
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
print("boot-args:", nv["Add"][guid]["boot-args"], "| dummy-pm:", a.dummy_pm, "| quirks:", a.quirk, "| text:", a.text_renderer, "| ret:", a.kernel_ret)
plistlib.dump(cfg, open(os.path.join(oc, "config.plist"), "wb"))
