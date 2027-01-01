#!/usr/bin/env python3
"""opencore.py X64 OUT MODEL [PROTOCOL...]: an OpenCore folder that starts the one boot.efi it finds, as MODEL, with Apple's protocols of its own but for each PROTOCOL named, and its log on the serial port."""
import pathlib
import plistlib
import shutil
import sys

x64, out, model = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), sys.argv[3]
shutil.rmtree(out, ignore_errors=True)
for name in ("BOOT/BOOTx64.efi", "OC/OpenCore.efi", "OC/Drivers/OpenRuntime.efi"):
    (out / "EFI" / name).parent.mkdir(parents=True, exist_ok=True)
    shutil.copy(x64 / "EFI" / name, out / "EFI" / name)
c = plistlib.loads((x64.parent / "Docs/Sample.plist").read_bytes())
c["ACPI"].update(Add=[], Delete=[], Patch=[])
c["Booter"].update(MmioWhitelist=[], Patch=[])
c["DeviceProperties"].update(Add={}, Delete={})
c["Kernel"].update(Add=[], Block=[], Force=[], Patch=[])
c["Misc"]["Boot"].update(ShowPicker=False, Timeout=0, HibernateMode="None", PickerMode="Builtin")
c["Misc"]["Debug"].update(AppleDebug=True, Target=0x4B, DisplayLevel=0x80000042)
c["Misc"]["Security"].update(ScanPolicy=0, SecureBootModel="Disabled", Vault="Optional", DmgLoading="Any", AllowSetDefault=False)
c["Misc"]["Serial"]["Init"] = False
c["Misc"].update(Entries=[], Tools=[])
c["PlatformInfo"]["Generic"].update(SystemProductName=model, SystemSerialNumber="W00000000001", MLB="M0000000000000001", SystemUUID="00000000-0000-0000-0000-000000000001", ROM=b"\x02\0\0\0\0\1")
c["UEFI"]["Drivers"] = [{"Arguments": "", "Comment": "", "Enabled": True, "LoadEarly": False, "Path": "OpenRuntime.efi"}]
c["UEFI"]["APFS"]["EnableJumpstart"] = False
for name in c["UEFI"]["ProtocolOverrides"]:
    c["UEFI"]["ProtocolOverrides"][name] = name not in sys.argv[4:]
(out / "EFI/OC/config.plist").write_bytes(plistlib.dumps(c))
