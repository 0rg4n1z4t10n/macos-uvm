#!/usr/bin/env python3
import os
import pathlib
import subprocess
import tempfile
import unittest

import series


class Series(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        root = self.root = pathlib.Path(self.folder.name)
        os.environ["UVM_SERIES_CACHE"] = str(root / "cache")
        self.write(root / "up/src", {"a.c": b"one\ntwo\n", "sub/b.c": b"three\r\nno end", "gone.c": b"x\n", "same.c": b"\xff\x00raw", "ünï.c": b"1\n"})
        up = root / "up"
        who = ["-c", "user.name=t", "-c", "user.email=t@example.com"]
        for words in (["init", "-q"], ["add", "-A"], [*who, "commit", "-qm", "x"], ["config", "uploadpack.allowAnySHA1InWant", "true"]):
            series.git(up, *words)
        commit = series.git(up, "rev-parse", "HEAD").decode().strip()
        self.listing = {
            "source": {"urls": [str(root / "nowhere"), "file://%s" % up], "commit": commit, "path": "src", "unused": ["gone.c"]},
            "patch": [{"name": "first", "why": "Why", "files": ["a.c", "ünï.c"]}, {"name": "second", "why": "Why too", "files": ["sub/b.c", "same.c"]}],
        }
        self.tree = root / "tree"
        self.write(self.tree, {"a.c": b"one\n2\n", "sub/b.c": b"three\r\nan end\n", "same.c": b"\xff\x00other", "ünï.c": b"2", "ours.c": b"ours\n"})

    def write(self, folder, files):
        for name, content in files.items():
            (folder / name).parent.mkdir(parents=True, exist_ok=True)
            (folder / name).write_bytes(content)

    def test_same_tree(self):
        series.prove(self.listing, self.tree)

    def test_twice_the_same_patches(self):
        for name in ("p", "q"):
            series.make(self.listing, self.tree, self.root / name)
        self.assertEqual(*[{p.name: p.read_bytes() for p in (self.root / name).iterdir()} for name in ("p", "q")])
        self.assertEqual(["01-first.patch", "02-second.patch"], sorted(p.name for p in (self.root / "p").iterdir()))

    def test_without_the_project(self):
        series.make(self.listing, self.tree, self.root / "p")
        (self.root / "up").rename(self.root / "away")
        series.apply(self.listing, self.root / "p", self.root / "out")
        self.assertEqual(b"one\n2\n", (self.root / "out/a.c").read_bytes())

    def test_an_executable_file(self):
        (self.tree / "a.c").chmod(0o755)
        series.prove(self.listing, self.tree)

    def refused(self, words):
        with self.assertRaises(SystemExit) as stop:
            series.prove(self.listing, self.tree)
        self.assertIn(words, str(stop.exception))

    def test_a_changed_file_in_no_patch(self):
        self.listing["patch"][1]["files"].remove("same.c")
        self.refused("in none of the patches: same.c")

    def test_a_file_that_is_missing(self):
        (self.tree / "same.c").unlink()
        self.refused("name them under unused: same.c")

    def test_an_unknown_file(self):
        self.listing["patch"][0]["files"].append("ours.c")
        self.refused("not a file of the project: ours.c")

    def test_another_commit(self):
        self.listing["source"]["commit"] = "0" * 40
        self.refused("can't be had")


if __name__ == "__main__":
    unittest.main()
