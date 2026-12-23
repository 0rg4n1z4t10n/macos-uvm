#!/usr/bin/env python3
"""Remove from an OpenCore EFI folder every kext, driver, tool and ACPI table
that its config.plist doesn't turn on, and the picker resources when
OpenCanopy is off. Usage: opencore-prune.py EFI_PARENT_DIR"""
import os, plistlib, shutil, sys

oc = os.path.join(sys.argv[1], "EFI", "OC")
cfg = plistlib.load(open(os.path.join(oc, "config.plist"), "rb"))

def enabled(entries, key="Path"):
    out = set()
    for e in entries:
        if isinstance(e, dict):
            if e.get("Enabled", True):
                out.add(e[key].split("/")[0])
        else:
            out.add(e.split("/")[0])
    return out

keep = {
    "Kexts": enabled(cfg["Kernel"]["Add"], "BundlePath"),
    "Drivers": enabled(cfg["UEFI"]["Drivers"]),
    "Tools": enabled(cfg["Misc"].get("Tools", [])),
    "ACPI": enabled(cfg["ACPI"]["Add"]),
}
for folder, names in keep.items():
    d = os.path.join(oc, folder)
    if not os.path.isdir(d):
        continue
    for name in sorted(os.listdir(d)):
        if name not in names:
            p = os.path.join(d, name)
            shutil.rmtree(p) if os.path.isdir(p) else os.remove(p)
            print("removed", folder + "/" + name)
if "OpenCanopy.efi" not in keep["Drivers"] and os.path.isdir(os.path.join(oc, "Resources")):
    shutil.rmtree(os.path.join(oc, "Resources"))
    print("removed Resources")
missing = [f"{folder}/{n}" for folder, names in keep.items() for n in names
           if not os.path.exists(os.path.join(oc, folder, n))]
if missing:
    sys.exit("config.plist turns on files that are missing: " + ", ".join(missing))
