#!/usr/bin/env python3
"""check.py PKG [VERSION]: whether a macos-uvm PKG holds what it should, on any system, before a Mac installs it.

UVM_REQUIRE_VMM=0 allows a PKG without the Intel VMM. Prints one line per problem."""
import importlib.machinery
import importlib.util
import os
import pathlib
import re
import struct
import sys

sys.dont_write_bytecode = True
here = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(here))
import pkg  # noqa: E402

loader = importlib.machinery.SourceFileLoader("codesign", str(here / "linux/bin/codesign"))
codesign = importlib.util.module_from_spec(importlib.util.spec_from_loader("codesign", loader))
loader.exec_module(codesign)

BIN, LIBEXEC, SHARE = "./usr/local/bin/", "./usr/local/libexec/macos-uvm/", "./usr/local/share/macos-uvm/"
NEEDED = [BIN + "uvm", BIN + "uvm-runner", LIBEXEC + "uvm-agent", SHARE + "bench.sh", SHARE + "examples/minimal/uvm.yaml", SHARE + "runner/guest/install-runner.sh", SHARE + "runner/recovery/layer.sh", SHARE + "examples/runner-recovery/uvm.yaml", SHARE + "licenses/NOTICE.md"]
VMM = [LIBEXEC + name for name in ("uvm-vmm", "uvm-vmm-core", "uvm-start", "apfs-volumes", "smc-osk", "firmware/BHYVE.fd", "opencore.img", "opencore-recovery.img", "recovery/mkrecovery.sh",
                                   "direct-boot.sh", "kexts.txt", "vmm/ci/mkbase.sh", "vmm/guest/build/uvm-init", "vmm/guest/build/uvm-net", "vmm/guest/build/uvm-pid1",
                                   "vmm/hostbase/build/hostfs")] + [SHARE + "licenses/hyperkit.txt"]
UNIVERSAL = {BIN + "uvm", BIN + "uvm-runner", LIBEXEC + "uvm-agent", LIBEXEC + "vmm/guest/build/uvm-init", LIBEXEC + "vmm/guest/build/uvm-net"}
ENTITLED = {BIN + "uvm": "com.apple.security.virtualization", LIBEXEC + "uvm-vmm-core": "com.apple.security.hypervisor"}
APPLES = re.compile(r"(boot\.efi|.*kernelcache.*|prelinkedkernel|BaseSystem.*|.*\.chunklist|.*\.dmg|kernel|.*\.ipsw)$", re.I)
INTEL, ARM = 0x01000007, 0x0100000C
DYLIBS, BUILD, MINIMUM, SIGNATURE = (0x0C, 0x80000018, 0x8000001F), 0x32, 0x24, 0x1D


def commands(program):
    at = 32
    for _ in range(struct.unpack_from("<I", program, 16)[0]):
        kind, size = struct.unpack_from("<II", program, at)
        yield kind, program[at:at + size]
        at += size


def program(name, data):
    parts = {kind: part for kind, _, part in pkg.slices(data)}
    if name in UNIVERSAL and set(parts) != {INTEL, ARM}:
        yield "%s: not for both processors" % name
    for kind, part in parts.items():
        if kind == INTEL and name not in ENTITLED and name not in UNIVERSAL and SIGNATURE not in (command for command, _ in commands(part)):
            continue
        try:
            signed = codesign.Program(name, part)
            yield from signed.problems()
            blobs = signed.blobs()
        except (KeyError, ValueError, struct.error) as error:
            yield "%s: no signature: %s" % (name, error)
            continue
        if b"Software Signing" in b"".join(content for slot, content in blobs.items() if slot >= 0x10000):
            yield "%s: signed by Apple" % name
        if ENTITLED.get(name, "").encode() not in blobs.get(5, b""):
            yield "%s: without the entitlement %s" % (name, ENTITLED[name])
        for kind, content in commands(part):
            if kind in DYLIBS:
                library = content[struct.unpack_from("<I", content, 8)[0]:].rstrip(b"\0").decode()
                if not library.startswith(("/usr/lib/", "/System/Library/")):
                    yield "%s: needs %s" % (name, library)
            if name in ENTITLED and kind in (BUILD, MINIMUM):
                oldest = struct.unpack_from("<I", content, 12 if kind == BUILD else 8)[0]
                if oldest > 15 << 16:
                    yield "%s: needs macOS %d.%d" % (name, oldest >> 16, oldest >> 8 & 0xFF)


def problems(path, version=None, vmm=True):
    parts = pkg.read(path)
    for name in ("Distribution", "component.pkg/Bom", "component.pkg/Payload", "component.pkg/PackageInfo"):
        if name not in parts:
            yield "%s is missing" % name
            return
    for name in ("Distribution", "component.pkg/PackageInfo"):
        if version and 'version="%s"' % version not in parts[name].decode():
            yield "%s: not version %s" % (name, version)
    if 'hostArchitectures="x86_64,arm64"' not in parts["Distribution"].decode():
        yield "Distribution: would ask for Rosetta"
    files, listed = pkg.payload(parts["component.pkg/Payload"]), pkg.listed(parts["component.pkg/Bom"])
    for name in sorted(files.keys() ^ listed.keys()):
        yield "%s: only in the %s" % (name, "Payload" if name in files else "Bom")
    for name, (mode, data) in files.items():
        folder = mode & 0o170000 == 0o040000
        if name in listed and listed[name] != ((mode, 0, 0) if folder else (mode, len(data), pkg.cksum(data))):
            yield "%s: not as the Bom has it" % name
        if name != "." and (not mode & 0o004 or folder and not mode & 0o001):
            yield "%s: not everyone may read it (%o)" % (name, mode)
        if APPLES.match(name.rsplit("/", 1)[-1]) and not folder:
            yield "%s: a file of Apple's" % name
        if data[:4] in (b"\xca\xfe\xba\xbe", b"\xcf\xfa\xed\xfe") and not name.endswith(".o"):
            yield from program(name, data)
            if not mode & 0o001 and not name.endswith(".dylib"):
                yield "%s: may not be run (%o)" % (name, mode)
    for name in NEEDED + (VMM if vmm else []):
        if name not in files:
            yield "%s is missing" % name
        elif not files[name][1]:
            yield "%s is empty" % name
    licences = files.get(SHARE + "licenses/NOTICE.md", (0, b""))[1].decode()
    for word in sorted(set(re.findall(r"`([A-Za-z0-9-]+\.txt)`", licences))):
        if vmm and not files.get(SHARE + "licenses/" + word, (0, b""))[1]:
            yield "licenses/%s: named in NOTICE.md and missing" % word
    for name in ("opencore.img", "opencore-recovery.img"):
        if LIBEXEC + name in files and b"<integer>999999</integer>" not in files[LIBEXEC + name][1]:
            yield "%s: without the place for the memory size" % name


def main():
    if len(sys.argv) not in (2, 3):
        sys.exit(__doc__)
    found = list(problems(*sys.argv[1:], vmm=os.environ.get("UVM_REQUIRE_VMM", "1") != "0"))
    print("\n".join(found) or "%s: no problems" % sys.argv[1])
    sys.exit(bool(found))


if __name__ == "__main__":
    main()
