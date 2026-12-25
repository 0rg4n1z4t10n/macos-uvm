#!/usr/bin/env python3
"""prepare.py XNU OPEN: put our stand-ins (this folder and OPEN, ../../open) into a fresh xnu-2422.115.4 source tree."""
import pathlib
import re
import shutil
import subprocess
import sys

here = pathlib.Path(__file__).resolve().parent
xnu, shared = map(pathlib.Path, sys.argv[1:])


def change(path, old, new):
    text = (xnu / path).read_text()
    if text.count(old) != 1:
        raise SystemExit(f"{path}: {text.count(old)} times: {old}")
    (xnu / path).write_text(text.replace(old, new))


def add(component, name, text, option="standard"):
    folder = xnu / component / ("Kernel" if component == "iokit" else "uvm")
    folder.mkdir(exist_ok=True)
    (folder / name).write_text(text)
    with open(xnu / component / "conf/files", "a") as f:
        f.write(f"\n{folder.relative_to(xnu)}/{name}\t{option}\n")


headers = xnu / "EXTERNAL_HEADERS/corecrypto"
shutil.rmtree(headers)
headers.mkdir()
for folder in shared / "corecrypto", here / "corecrypto":
    for f in folder.glob("*.h"):
        shutil.copy(f, headers)

# HFS has its own "true" and "false".
change("EXTERNAL_HEADERS/corecrypto/cc.h", "#include <stdbool.h>\n", "")
change("EXTERNAL_HEADERS/corecrypto/cc_priv.h", "#include <corecrypto/cc.h>\n", "#include <corecrypto/cc.h>\n#include <stdbool.h>\n")

# From the shared file: what 2013's function table has.
crypto = (shared / "uvm_crypto.c").read_text().replace("#include <kern/startup.h>\n", "")
parts = dict(re.findall(r"^#pragma mark ([^\n]*)\n(.*?)(?=^#pragma mark |\Z)", crypto, re.M | re.S))
des = parts["Unimplemented algorithms"].split("static int\nrsa_make_pub_stub")
assert len(des) == 2
text = crypto.split("#pragma mark")[0] + "".join(f"#pragma mark {n}\n{parts[n]}" for n in ("Digests", "HMAC", "AES"))
add("osfmk", "uvm_crypto.c", text + des[0] + (here / "uvm_crypto_register.c").read_text())
shutil.copy(shared / "uvm_crypto.h", xnu / "osfmk/uvm")
add("bsd", "uvm_pthread.c", (here / "uvm_pthread.c").read_text())
add("iokit", "uvm_platform.cpp", (here / "uvm_platform.cpp").read_text(), "optional iokitcpp")

entry = ("   {", "     'IOClass'         = UVMPlatformExpert;", "     'IOProviderClass' = IOPlatformExpertDevice;",
         "     'IOProbeScore'    = 1000:32;", "   },")
change("iokit/KernelConfigTables.cpp", '"("\n', '"("\n' + "".join(f'"{line}"\n' for line in entry))

change("bsd/conf/MASTER.x86_64", "NFS VPN FILESYS libdriver ]\n#  PROFILE", "NFS VPN FILESYS libdriver mockfs ]\n#  PROFILE")
# The device reports its base cut to 32 bits, which loses the kernel address: read through the device instead.
change("bsd/miscfs/mockfs/mockfs_vfsops.c", "mockfs_memory_backed = memdev_info.mi_mdev;", "mockfs_memory_backed = FALSE;")

subprocess.run(["patch", "-s", "-f", "-p1", "-d", xnu, "-i", here / "xnu.patch"], check=True)
