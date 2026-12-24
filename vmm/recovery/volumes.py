#!/usr/bin/env python3
"""Print "IDENTIFIER<TAB>NAME" for each APFS volume whose container lives on DISK (e.g. disk4)."""
import plistlib, subprocess, sys

disk = sys.argv[1].replace("/dev/", "")
info = plistlib.loads(subprocess.check_output(["diskutil", "list", "-plist"]))
for d in info.get("AllDisksAndPartitions", []):
    stores = [s["DeviceIdentifier"] for s in d.get("APFSPhysicalStores", [])]
    if any(s == disk or s.startswith(disk + "s") for s in stores):
        for v in d.get("APFSVolumes", []):
            print("%s\t%s" % (v["DeviceIdentifier"], v.get("VolumeName", "")))
