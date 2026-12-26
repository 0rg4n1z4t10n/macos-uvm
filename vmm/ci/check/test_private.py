#!/usr/bin/env python3
import pathlib
import struct
import tempfile
import unittest

import private

AT = "@"


class Private(unittest.TestCase):
    def found(self, text, path="a.md", listed=""):
        with tempfile.TemporaryDirectory() as folder:
            tree = pathlib.Path(folder)
            (tree / path).write_bytes(text if isinstance(text, bytes) else text.encode())
            if listed:
                (tree / "REUSE.toml").write_text('[[annotations]]\npath = ["%s"]\n' % listed)
            return private.check(tree, [path])

    def test_home_folders(self):
        self.assertEqual(self.found("one\ncd /Users/" + "jane/Desktop"), ["a.md:2: a home folder"])
        self.assertEqual(len(self.found("/home/" + "jane")), 1)
        self.assertEqual(self.found("/Users/runner/work /Users/admin. /home/runner/x $WORK/home/state"), [])

    def test_addresses(self):
        line = "write to jane.doe" + AT + "mail.org."
        self.assertEqual(self.found(line), ["a.md:1: an email address"])
        self.assertEqual(self.found(line, "LICENSE-x"), [])
        self.assertEqual(self.found(line, "code.c", "code.c"), [])
        self.assertEqual(self.found("t@example.com noreply@anthropic.com https://x:$token@github.com uses: actions/checkout@v4 "
                                    "+@unittest.skipUnless icon@2x.png 1+n@users.noreply.github.com"), [])
        self.assertNotIn("jane", "".join(self.found(line)))

    def test_machines(self):
        self.assertEqual(self.found("one\nioreg -l | grep IOPlatform" + "SerialNumber", "a.sh"), ["a.sh:2: what identifies a machine"])
        self.assertEqual(len(self.found("curl -s https://api.ipify" + ".org", "a.sh")), 1)

    def test_pictures(self):
        def png(*kinds):
            return b"\x89PNG\r\n\x1a\n" + b"".join(struct.pack(">I4s", 1, kind) + b"x" + b"crc." for kind in kinds)
        self.assertEqual(self.found(png(b"IHDR", b"IDAT", b"IEND"), "a.png"), [])
        self.assertEqual(len(self.found(png(b"IHDR", b"eXIf", b"IDAT", b"IEND"), "a.png")), 1)
        self.assertEqual(self.found(b"\xff\xd8\xff\xe0\0\4ab\xff\xda\0\0", "a.jpg"), [])
        self.assertEqual(len(self.found(b"\xff\xd8\xff\xe1\0\4ab\xff\xda\0\0", "a.jpg")), 1)


if __name__ == "__main__":
    unittest.main()
