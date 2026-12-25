#!/usr/bin/env python3
"""Tests of service-layer.py and of all its recipes, with a made-up system."""
import json, os, pathlib, plistlib, subprocess, sys, tempfile, unittest

HERE = pathlib.Path(__file__).resolve().parent
RECIPES = sorted(p.stem for p in (HERE / "services").glob("*.json"))


def tool(*args):
    return subprocess.run([sys.executable, HERE / "service-layer.py", *map(str, args)], capture_output=True, text=True)


class Layer(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory(); self.addCleanup(self.dir.cleanup)
        self.root, self.out = pathlib.Path(self.dir.name, "root"), pathlib.Path(self.dir.name, "layer")

    def system(self, labels, folder="LaunchDaemons"):
        d = self.root / "System/Library" / folder; d.mkdir(parents=True, exist_ok=True)
        for i, label in enumerate(labels):
            (d / f"{i}.plist").write_bytes(plistlib.dumps({"Label": label}))

    def test_every_recipe(self):
        labels = {j for r in RECIPES for j in json.loads((HERE / "services" / (r + ".json")).read_text()).get("jobs", [])}
        self.system(labels, "LaunchDaemons.uvm-disabled")
        for name in RECIPES:
            out = self.out / name
            r = tool(self.root, out, name); self.assertEqual((r.returncode, r.stderr), (0, ""))
            layer = json.loads((out / "uvm-layer.json").read_text())
            self.assertTrue(layer["services"] or layer["path"])
            for path in layer["path"]:
                self.assertTrue(all(os.access(f, os.X_OK) for f in (out / path).iterdir()))
            for path in layer["services"]:
                job = plistlib.loads((out / path).read_bytes()); self.assertTrue(job["Label"])
                for arg in job.get("ProgramArguments", []):
                    self.assertNotIn("@", arg)
                    if arg.startswith("/Volumes/"):
                        self.assertTrue(os.access(out / arg.removeprefix(f"/Volumes/{name}/"), os.X_OK), arg)
            script = tool("--try", name).stdout
            self.assertGreater(script.count("\ncheck "), 0)
            self.assertEqual(subprocess.run(["bash", "-n"], input=script, text=True).returncode, 0)

    def test_needs_come_first_and_once(self):
        self.system(["com.apple.MobileFileIntegrity", "com.apple.trustd", "com.apple.bsd.dirhelper", "com.apple.securityd"])
        r = tool(self.root, self.out, "keychain", "code-signing"); self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual([s.split("/")[1] for s in json.loads((self.out / "uvm-layer.json").read_text())["services"]],
                         [f"com.apple.{n}.plist" for n in ("MobileFileIntegrity", "trustd", "bsd.dirhelper", "securityd")])

    def test_missing(self):
        self.system(["com.apple.trustd"])
        r = tool(self.root, self.out, "code-signing"); self.assertIn("com.apple.MobileFileIntegrity", r.stderr); self.assertNotEqual(r.returncode, 0)
        self.assertFalse(self.out.exists())
        self.assertIn("there are accounts", tool(self.root, self.out, "nothing").stderr)

    def test_adduser(self):
        etc = pathlib.Path(self.dir.name, "etc"); etc.mkdir(); env = dict(os.environ, ETC=str(etc), HOMES=self.dir.name)
        for f in ("master.passwd", "passwd"):
            (etc / f"{f}.apple").write_text("root:*:0:0:\n"); (etc / f).symlink_to(f"{f}.apple")
        (etc / "apple").mkdir(); (etc / "apple/su").write_text("apple\n"); (etc / "apple/login").write_text("login\n"); (etc / "pam.d").symlink_to("apple")
        add = lambda *a: subprocess.run([HERE / "services/accounts/uvm-adduser", *a], env=env, capture_output=True, text=True)
        r = add("try", str(os.getuid() or 1501)); self.assertEqual((r.returncode, r.stderr), (0, ""))
        self.assertIn(f"\ntry:*:{os.getuid() or 1501}:20::0:0:try:{self.dir.name}/try:/bin/bash\n", (etc / "master.passwd").read_text())
        self.assertEqual((etc / "passwd.apple").read_text(), "root:*:0:0:\n")
        self.assertIn("pam_rootok", (etc / "pam.d/su").read_text()); self.assertEqual([(etc / f).read_text() for f in ("apple/su", "pam.d/login")], ["apple\n", "login\n"])
        self.assertEqual([add(*a).returncode for a in (("try", "7"), ("other", str(os.getuid() or 1501)), ("a b", "8"), ("x", "y"))], [1, 1, 2, 2])

    def test_try(self):
        script = tool("--try", "settings").stdout.split("\ncheck ")[0]
        run = lambda line: subprocess.run(["bash", "-c", script + "\n" + line + "\nexit $bad"], capture_output=True, text=True)
        self.assertEqual(run("check 'echo a b' '^a b$' 0").stdout, "ok   echo a b\n")
        self.assertEqual(run("check 'exit 3' '^$' 3").returncode, 0)
        r = run("check 'echo a; exit 2' a 0"); self.assertEqual((r.returncode, r.stdout), (1, "FAIL echo a; exit 2: status 2: a\n"))


if __name__ == "__main__":
    unittest.main()
