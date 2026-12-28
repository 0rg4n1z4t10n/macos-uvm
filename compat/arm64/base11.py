"""The recovery disk in a restore image of macOS 11."""
import plistlib
from look import open_disk


def recovery(im):
    for i in plistlib.loads(im.file("BuildManifest.plist"))["BuildIdentities"]:
        if i["Info"]["DeviceClass"].lower() == "j274ap" and "BaseSystem" in i["Manifest"]:
            path = i["Manifest"]["BaseSystem"]["Info"]["Path"]
            return open_disk(im, path if path in im.files else next(n for n in im.files if n.split("/")[-1] == path.split("/")[-1]))
