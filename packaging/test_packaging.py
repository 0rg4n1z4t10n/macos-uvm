#!/usr/bin/env python3
"""The PKG writer, its reader and the check of a PKG, on small examples."""
import os
import pathlib
import struct
import subprocess
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True
here = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(here))
import check  # noqa: E402
import pkg  # noqa: E402


def program(kind, libraries=("/usr/lib/libSystem.B.dylib",)):
    """A Mach-O file with a header, a text segment and a linkedit segment, and no code."""
    commands = struct.pack("<II16sQQQQ4I", 0x19, 72, b"__TEXT", 1 << 32, 0x4000, 0, 0x4000, 5, 5, 0, 0) + struct.pack("<II16sQQQQ4I", 0x19, 72, b"__LINKEDIT", (1 << 32) + 0x4000, 0x4000, 0x4000, 16, 1, 1, 0, 0)
    commands += struct.pack("<II16s", 0x1B, 24, bytes(16)) + struct.pack("<6I", 0x32, 24, 1, 13 << 16, 15 << 16, 0)
    for library in libraries:
        name = library.encode() + b"\0"
        name += bytes(-len(name) % 8)
        commands += struct.pack("<6I", 0x0C, 24 + len(name), 24, 2, 0, 0) + name
    return (struct.pack("<8I", 0xFEEDFACF, kind, 3 if kind == check.INTEL else 0, 2, 4 + len(libraries), len(commands), 0, 0) + commands).ljust(0x4010, b"\0")


class Packaging(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root, self.package = pathlib.Path(folder.name, "root"), pathlib.Path(folder.name, "a.pkg")
        self.root.mkdir(0o755)

    def put(self, name, data, mode=0o644):
        path = self.root / name.removeprefix("./")
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        path.chmod(mode)
        return path

    def tool(self, name, *words):
        return subprocess.run([here / "linux/bin" / name, *words], capture_output=True, text=True)

    def files(self):
        pkg.write(self.root, "a.b", "1.2", self.package)
        return pkg.payload(pkg.read(self.package)["component.pkg/Payload"])

    def test_checksum_is_the_posix_one(self):
        for data in (b"", b"a", b"123456789", bytes(range(256)) * 300):
            self.assertEqual(str(pkg.cksum(data)), subprocess.run(["cksum"], input=data, capture_output=True).stdout.split()[0].decode())

    def test_what_goes_in_comes_out(self):
        self.put("usr/a", b"one")
        self.put("usr/local/z", b"", 0o755)
        self.put("usr/local/\u00e9", b"x" * 100000)
        files = self.files()
        self.assertEqual({name: data for name, (mode, data) in files.items() if mode & 0o100000}, {"./usr/a": b"one", "./usr/local/z": b"", "./usr/local/\u00e9": b"x" * 100000})
        self.assertEqual(files["./usr/local/z"][0], 0o100755)
        listed = pkg.listed(pkg.read(self.package)["component.pkg/Bom"])
        self.assertEqual(listed["./usr/a"], (0o100644, 3, pkg.cksum(b"one")))
        self.assertEqual(listed.keys(), files.keys())

    def test_damage_is_noticed(self):
        self.put("a", b"one")
        self.files()
        data = bytearray(self.package.read_bytes())
        data[-40] ^= 1
        self.package.write_bytes(data)
        with self.assertRaisesRegex(ValueError, "damaged"):
            pkg.read(self.package)

    def test_signatures(self):
        parts = [self.put(name, program(kind), 0o755) for name, kind in (("intel", check.INTEL), ("arm", check.ARM))]
        both = self.root / "both"
        self.assertEqual(self.tool("lipo", "-create", "-output", both, *parts).returncode, 0)
        self.assertEqual(self.tool("lipo", both, "-verify_arch", "arm64", "x86_64").returncode, 0)
        wish = self.put("wish", b'<?xml version="1.0"?><plist version="1.0"><dict><key>a.b</key><true/></dict></plist>')
        self.assertEqual(self.tool("codesign", "-f", "-s", "-", "--entitlements", wish, both).stderr, "")
        self.assertEqual(self.tool("codesign", "--verify", both).stderr, "")
        self.assertIn("a.b", self.tool("codesign", "--display", "--entitlements", "-", both).stdout)
        data = bytearray(both.read_bytes())
        data[0x4000 + 0x2000] ^= 1
        both.write_bytes(data)
        self.assertIn("page 2 was changed", self.tool("codesign", "--verify", both).stderr)

    def test_check(self):
        for name in check.NEEDED + check.VMM:
            self.put(name, b"<integer>999999</integer>" if name.endswith(".img") else b"text")
        self.assertEqual(self.found(), [])
        (self.root / "usr/local/bin/uvm-runner").unlink()
        self.put(check.SHARE + "licenses/NOTICE.md", b"see `edk2-Bhyve.txt`")
        self.put(check.LIBEXEC + "BaseSystem.dmg", b"x")
        self.put(check.LIBEXEC + "secret", b"x", 0o600)
        self.put(check.BIN + "uvm", program(check.ARM, ["/opt/homebrew/lib/a.dylib"]), 0o755)
        self.assertEqual(self.tool("codesign", "-f", "-s", "-", self.root / "usr/local/bin/uvm").stderr, "")
        self.assertEqual(self.found(), [
            check.BIN + "uvm-runner is missing", check.BIN + "uvm: needs /opt/homebrew/lib/a.dylib", check.BIN + "uvm: not for both processors",
            check.BIN + "uvm: without the entitlement com.apple.security.virtualization", check.LIBEXEC + "BaseSystem.dmg: a file of Apple's",
            check.LIBEXEC + "secret: not everyone may read it (100600)", "licenses/edk2-Bhyve.txt: named in NOTICE.md and missing"])

    def found(self):
        pkg.write(self.root, "a.b", "1.2", self.package)
        return sorted(check.problems(self.package, "1.2"))


if __name__ == "__main__":
    os.umask(0o022)
    unittest.main()
