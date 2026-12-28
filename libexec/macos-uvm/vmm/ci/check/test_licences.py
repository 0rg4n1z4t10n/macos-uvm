#!/usr/bin/env python3
import pathlib
import tempfile
import unittest

import licences

SOURCE = "https://example.org/theirs"
THEIRS = "/* Copyright (c) 2011 Somebody Else */\n" + "".join("static int adapted_function_number_%d(int argument);\n" % i for i in range(20))
LIST = """version = 1
[[annotations]]
path = "**"
SPDX-FileCopyrightText = "ours"
SPDX-License-Identifier = "Apache-2.0"
[[annotations]]
path = ["vmm/theirs.c"]
SPDX-FileCopyrightText = "see each file"
SPDX-License-Identifier = "BSD-2-Clause"
SPDX-FileComment = "Adapted from %s"
"""


class Check(unittest.TestCase):
    def found(self, files, table=LIST % SOURCE):
        with tempfile.TemporaryDirectory() as folder:
            tree = pathlib.Path(folder)
            for name, text in {"REUSE.toml": table, "vmm/theirs.c": THEIRS, **files}.items():
                (tree / name).parent.mkdir(parents=True, exist_ok=True)
                (tree / name).write_text(text)
            return licences.check(tree, ["vmm/theirs.c", *files])

    def test_our_own_file_needs_nothing(self):
        self.assertEqual(self.found({"vmm/ours.c": "int ours_alone_and_long_enough_to_count(void);\n"}), [])

    def test_somebody_elses_notice(self):
        self.assertIn("holds a notice", self.found({"vmm/new.c": THEIRS.replace("adapted", "another")})[0])

    def test_moved_code(self):
        self.assertIn("moved code keeps its licence", self.found({"vmm/split.c": "\n".join(THEIRS.splitlines()[1:12])})[0])

    def test_a_few_equal_lines_are_fine(self):
        self.assertEqual(self.found({"vmm/user.c": "\n".join(THEIRS.splitlines()[1:6])}), [])

    def test_a_lost_notice(self):
        self.assertEqual(self.found({"vmm/theirs.c": "int x;\n"}), ["vmm/theirs.c: has lost its authors' notice"])

    def test_a_patch_for_another_project(self):
        self.assertIn("another project's osfmk/a.c", self.found({"vmm/a.patch": "--- a/osfmk/a.c\n+++ b/osfmk/a.c\n"})[0])
        self.assertEqual(self.found({"vmm/b.patch": "--- a/vmm/a.c\n+++ b/vmm/a.c\n"}), [])

    def test_a_listed_file_without_a_source(self):
        self.assertIn("name its source", self.found({}, LIST % "somewhere")[0])

    def test_no_folders(self):
        self.assertIn("name each file", self.found({}, (LIST % SOURCE).replace("vmm/theirs.c", "vmm/*"))[0])


if __name__ == "__main__":
    unittest.main()
