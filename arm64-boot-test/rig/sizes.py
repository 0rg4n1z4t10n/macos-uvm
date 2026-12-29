#!/usr/bin/env python3
"""sizes.py: what each choice in the boot test's window downloads, in bytes, read from Apple's restore images: their tables of contents and manifests, nothing else."""
import importlib.util
import pathlib
import plistlib
import re

HERE = pathlib.Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("apple_parts", HERE / "apple-parts.py")
parts = importlib.util.module_from_spec(spec)
spec.loader.exec_module(parts)
SOURCES = [(HERE / "../src/fetch.m").read_text(), (HERE / "../old/fetch/old.m").read_text()]
RECOVERY = [("RestoreKernelCache", "KernelCache"), ("RestoreDeviceTree", "DeviceTree"), ("RestoreTrustCache", "StaticTrustCache"), ("RestoreRamDisk",), ("Ap,BaseSystemTrustCache", "BaseSystemTrustCache"), ("BaseSystem",)]
FULL = ["OS", "Cryptex1,SystemOS", "Cryptex1,AppOS", "Ap,SystemVolumeCanonicalMetadata"]

for text in SOURCES:
    for version, path in re.findall(r'\{@"([0-9.]+)",.*?@"([^" ]+Restore\.ipsw)"', text):
        parts.IMAGE = "https://updates.cdn-apple.com/" + path
        try:
            files = parts.entries()
            manifest = plistlib.loads(parts.read(files["BuildManifest.plist"]))
        except Exception as e:
            print(version, "can't be read:", type(e).__name__, e, flush=True)
            continue
        ids = [i for i in manifest["BuildIdentities"] if i["Info"].get("RestoreBehavior") == "Erase"]
        one = next((i for i in ids if i["Info"]["DeviceClass"] == "vma2macosap"), next((i for i in ids if i["Info"]["DeviceClass"] == "j274ap"), None))
        if not one:
            print(version, "has no part for a VM", flush=True)
            continue
        def size(keys):
            path = next((one["Manifest"][k]["Info"].get("Path") for k in keys if k in one["Manifest"]), None)
            return files[path][1:3] if path in files else (0, 0)
        recovery = [size(k) for k in RECOVERY]
        full = {k: size([k]) for k in FULL}
        print(version, manifest["ProductBuildVersion"], "recovery", sum(s[0] for s in recovery), "base", recovery[5], "full", sum(s[0] for s in full.values()), full, flush=True)
