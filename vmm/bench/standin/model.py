"""What test.sh pretends each setting to cost, in seconds of an imagined Mac."""
import re

SECONDS = {"serial=0": 1.5, "delay_above_gb=1": 1.2, "keepsyms=1": 0.7}
SLOWER = {"uvm.fork=0": 0.3, "uvm.warm=0": 0.6}
SWITCHES = {("FRESH_MEMORY", "0"): 0.9, ("TRIM", "0"): 1.0, ("PAGE_CHUNK", "0"): 0.4,
            ("VMNET_WAIT", "1"): 0.3, ("MEM_UNALIGNED", "1"): 0.6}
IMAGE = {"hfs": 0, "hfs-libnetwork": 0, "hfs-one": 0.4, "hfs-one-list": 0.7, "hfs-hashes": 0.5, "hfs-list": 0.3, "hfs-before": 1.2, "hfs-before-libnetwork": 1.2, "now": 0.6, "now-before": 1.1, "init-before": 1.9, "now-bigsig": 1.0, "now-packed": 1.8, "init": 1.4, "init-bigsig": 2.3, "init-packed": 3.1,
         "launchd-only": 5.6, "launchd": 14.0}


def cost(disk, image, args, switches):
    t = 4.0 + IMAGE[image] + (0.8 if disk.startswith("ahci") else 0)
    t += sum(s for arg, s in SECONDS.items() if arg not in args.split()) + sum(s for arg, s in SLOWER.items() if arg in args.split())
    return t + sum(s for (name, value), s in SWITCHES.items() if switches.get(name) == value)


def web(named, image):
    """From the first command to the first name found."""
    return (0.5 if named else 6.0) + (0 if image.startswith("hfs") and "libnetwork" not in image else 1.3)


def firmware(image, settings):
    switches = {"FRESH_MEMORY": "0", "TRIM": "0", "PAGE_CHUNK": "0", **{k[8:]: v for k, v in settings.items() if k.startswith("UVM_VMM_")}}
    t = cost("ahci-hd", image, settings["BOOT_ARGS"], switches) + 8
    t += 6 if settings["FWNAME"] == "BHYVE" else 0
    return t + (2 if settings["FB"] == "1" else 0) + (0 if settings["SMC"] else 0.5)
