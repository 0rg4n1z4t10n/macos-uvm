"""What test.sh pretends each setting to cost, in seconds of an imagined Mac."""
import re

SECONDS = {"serial=0": 1.5, "delay_above_gb=1": 1.2, "keepsyms=1": 0.7}
SLOWER = {"uvm.fork=0": 0.3, "uvm.warm=0": 0.6}
SWITCHES = {("FRESH_MEMORY", "0"): 0.9, ("TRIM", "0"): 1.0, ("PAGE_CHUNK", "0"): 0.4,
            ("VMNET_WAIT", "1"): 0.3, ("MEM_UNALIGNED", "1"): 0.6}
IMAGE = {"hfs": 0, "hfs-libnetwork": 0, "now": 0.6, "now-bigsig": 1.0, "now-packed": 1.8, "init": 1.4, "init-bigsig": 1.8, "init-packed": 2.6,
         "launchd-only": 5.6, "launchd": 14.0}


def cost(disk, image, args, switches):
    t = 4.0 + IMAGE[image] + (0.8 if disk.startswith("ahci") else 0)
    t += sum(s for arg, s in SECONDS.items() if arg not in args.split()) + sum(s for arg, s in SLOWER.items() if arg in args.split())
    return t + sum(s for (name, value), s in SWITCHES.items() if switches.get(name) == value)


def web(named, image):
    """From the first command to the first name found."""
    return (0.5 if named else 6.0) + (0 if image == "hfs" else 1.3)


def firmware(image, settings):
    switches = {"FRESH_MEMORY": "0", "TRIM": "0", "PAGE_CHUNK": "0", **{k[8:]: v for k, v in settings.items() if k.startswith("UVM_VMM_")}}
    t = cost("ahci-hd", image, settings["BOOT_ARGS"], switches) + 8
    t += 6 if settings["FWNAME"] == "BHYVE" else 0
    return t + (2 if settings["FB"] == "1" else 0) + (0 if settings["SMC"] else 0.5)
