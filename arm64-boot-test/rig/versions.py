#!/usr/bin/env python3
"""versions.py: what a start of each macOS in versions.txt needs from Apple's restore image. Reads the images' tables of contents and manifests, and prints names and sizes only."""
import importlib.util
import pathlib
import plistlib

HERE = pathlib.Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("apple_parts", HERE / "apple-parts.py")
parts = importlib.util.module_from_spec(spec)
spec.loader.exec_module(parts)
WANTED = [("kernel", ("RestoreKernelCache", "KernelCache")), ("tree", ("RestoreDeviceTree", "DeviceTree")), ("trust", ("RestoreTrustCache", "StaticTrustCache")),
          ("ramdisk", ("RestoreRamDisk",)), ("base trust", ("Ap,BaseSystemTrustCache", "BaseSystemTrustCache")), ("base", ("BaseSystem",))]

for line in (HERE / "../versions.txt").read_text().splitlines():
    version, build, parts.IMAGE = line.split()
    try:
        files = parts.entries()
        manifest = plistlib.loads(parts.read(files["BuildManifest.plist"]))
    except Exception as e:
        print(f"{version} {build}: can't be read: {type(e).__name__} {e}", flush=True)
        continue
    kinds = sorted({one["Info"].get("DeviceClass", "") for one in manifest["BuildIdentities"]})
    vm = [one for one in manifest["BuildIdentities"] if "vma2" in one["Info"].get("DeviceClass", "") and one["Info"].get("RestoreBehavior") == "Erase"]
    print(f"{version} {build}: image {sum(f[1] for f in files.values()) / 1e9:.1f} GB, {len(kinds)} kinds of machine, " + ("one of them a VM" if vm else "no VM: " + " ".join(kinds)), flush=True)
    if not vm:
        continue
    total = 0
    for name, keys in WANTED:
        path = next((vm[0]["Manifest"][k]["Info"]["Path"] for k in keys if k in vm[0]["Manifest"]), None)
        if path not in files:
            print(f"  {name}: none")
            continue
        total += files[path][1]
        print(f"  {name}: {files[path][1] / 1e6:.1f} MB, {'packed' if files[path][0] else 'stored'}, {path}")
    print(f"  together {total / 1e6:.0f} MB; other parts: " + " ".join(sorted(set(vm[0]["Manifest"]) - {k for _, keys in WANTED for k in keys})), flush=True)
