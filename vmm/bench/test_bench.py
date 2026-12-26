#!/usr/bin/env python3
import subprocess, collections, contextlib, io, json, os, random, re, sys, tempfile, unittest

here = os.path.dirname(os.path.abspath(__file__))
root = os.path.join(here, "..", "..")
sys.path[:0] = [here, os.path.join(here, "standin")]
import bench, model


def read(*path):
    with open(os.path.join(root, *path), errors="replace") as f:
        return f.read()


def seconds(config):
    if config["START"] == "firmware":
        return model.firmware(config["IMAGE"], config)
    switches = {k.replace("UVM_VMM_", ""): v for k, v in config.items()}
    return model.cost(config["DISKDEV"], config["IMAGE"], config["BOOT_ARGS"], switches)


def made_up(folder, blocks, spread=0.15, lose=(), cut=()):
    rnd = random.Random(4)
    for block, starts in blocks.items():
        if block in lose:
            continue
        mac, drift = rnd.uniform(0.9, 1.6), rnd.uniform(0, 0.03)
        lines = ["BLOCK test %s made-up macOS 24H241 0000000" % block, "HOST 500 40 570 700"]
        for pos, name in enumerate(starts):
            t = seconds(bench.configuration(name)) * mac * (1 + drift * pos) + rnd.expovariate(1 / spread) + (5 if pos == 0 else 0)
            config = bench.configuration(name)
            found = t + model.web(config["NETKEY"], config["IMAGE"]) + rnd.expovariate(1 / spread)
            failed = name == "add:first" and rnd.random() < 0.3
            lines.append("START %d %s %s" % (pos, name, "- - - -" if failed else "%.2f %.2f %.2f %.2f" % (t - 0.3, t, found, found + 0.1)))
        os.makedirs(os.path.join(folder, block))
        with open(os.path.join(folder, block, "bench.txt"), "w") as f:
            f.write("\n".join(lines + ([] if block in cut else ["HOST 520 41 900 700", "DONE"])) + "\n")


def run(*args):
    out = io.StringIO()
    old, sys.argv = sys.argv, ["bench.py", *args]
    try:
        with contextlib.redirect_stdout(out):
            bench.main()
    finally:
        sys.argv = old
    return out.getvalue()


class Plan(unittest.TestCase):
    def setUp(self):
        self.blocks = bench.blocks(6, 3)

    def test_eight_starts_at_most(self):
        self.assertLessEqual(max(map(len, self.blocks.values())), 8)

    def test_every_piece_has_its_boots(self):
        count = collections.Counter(c for block in self.blocks.values() for c in block[1:])
        for piece in bench.OFF:
            self.assertEqual(count["off:" + piece], 6, piece)
        self.assertEqual(count["try:program"], 6)
        for step, _ in bench.steps():
            self.assertGreaterEqual(count["add:" + step], 3, step)

    def test_pieces_change_places(self):
        places = collections.defaultdict(set)
        for block in self.blocks.values():
            for pos, config in enumerate(block):
                places[config].add(pos)
        for piece in bench.OFF:
            self.assertGreaterEqual(len(places["off:" + piece]), 3, piece)

    def test_the_last_step_is_the_finished_set(self):
        self.assertEqual(bench.steps()[-1][1], bench.FINISHED)

    def test_each_step_and_each_piece_changes_something(self):
        every = [config for _, config in bench.steps()]
        for a, b in zip(every, every[1:]):
            self.assertNotEqual(a, b)
        for piece in bench.OFF:
            self.assertNotEqual(bench.off(piece), bench.ON_APFS if piece in bench.OFF_IMAGES else bench.FINISHED)

    def test_neighbours_are_on_one_mac(self):
        names = [name for name, _ in bench.steps()]
        for before, after in zip(names, names[1:]):
            self.assertEqual(sum("add:" + before in b and "add:" + after in b for b in self.blocks.values()), 3)

    def test_entries_are_in_the_record(self):
        text = read("docs", "boot-decisions.md")
        for entry in [x[0] for x in bench.OFF.values()] + [x[1] for x in bench.ADD] + [x[0] for x in bench.LEFT_OUT] + [x[0] for x in bench.TRY.values()]:
            self.assertIn("\n## %d. " % entry, text)


class Settings(unittest.TestCase):
    """A setting that nobody reads would make a piece look worthless."""

    def test_direct_boot(self):
        script, vmm = read("vmm", "ci", "direct-boot.sh"), ""
        for folder, _, files in os.walk(os.path.join(root, "vmm", "hv", "src")):
            vmm += "".join(read(os.path.relpath(os.path.join(folder, f), root)) for f in files if f.endswith(".c"))
        configs = [c for c in [bench.configuration("try:" + p) for p in bench.TRY] + [bench.off(p) for p in bench.OFF] + [c for _, c in bench.steps()] if c["START"] != "firmware"]
        for key in set().union(*configs) - {"START", "IMAGE", "NETKEY"}:
            if key.startswith("UVM_"):
                self.assertRegex(vmm, r'(getenv|weakens)\("%s"\)' % key)
            else:
                self.assertRegex(script, r"\$\{?%s\b" % key)

    def test_defaults_are_in_the_finished_set(self):
        script = read("vmm", "ci", "direct-boot.sh") + read("vmm", "ci", "mkbase.sh")
        lists = os.path.join(root, "vmm", "toggles", "toggles.")
        lines = subprocess.check_output(["awk", "-v", "version=15.8.5", "-v", "when=start", "-f", lists + "awk", lists + "tsv"], universal_newlines=True).splitlines()
        start = dict(line.split("=", 1) for line in lines)
        self.assertEqual(start["BOOT_ARGS"], bench.FINISHED["BOOT_ARGS"])
        for name, config in bench.steps():
            if config["START"] == "direct":
                self.assertLessEqual(set(bench.PRODUCT), set(config), "%s: direct-boot.sh would turn the rest on" % name)
        for key, value in {**bench.PRODUCT, **bench.CUTS}.items():
            self.assertEqual(start[key], "kexts.txt" if key == "UVM_VMM_KEXTS" else value)
        for key, value in {"DISKDEV": bench.FINISHED["DISKDEV"], "UVM_VMM_FRESH_MEMORY": "1", "UVM_VMM_TRIM": "1", "UVM_VMM_PAGE_CHUNK": "1", "UVM_VMM_BOOT_FLAGS": "0x49"}.items():
            self.assertEqual(start[key], value)
        for text in ("CPUS:-4", "MEM:-4G", "ROOTFS:-hfs"):
            self.assertIn(text, script)
        self.assertIn("strtoul(bf, NULL, 0) : 0x49;", read("vmm", "hv", "src", "lib", "firmware", "kcboot.c"))

    def test_process_1_reads_its_arguments(self):
        sources = read("vmm", "guest", "init.c") + read("vmm", "guest", "pid1.c")
        for arg in bench.OLD_ARGS.split():
            self.assertIn('"%s' % arg.partition("=")[0], sources)

    def test_firmware_start(self):
        script = read("vmm", "ci", "vm-up.sh")
        for key in set(bench.FIRST) - {"START", "IMAGE"} - set(bench.OLD_WAYS):
            self.assertRegex(script, r"\$\{%s[:}-]" % key)
        self.assertGreater(script.index('--preserve-env="$(env | sed'), script.index("export UVM_VMM_TRACE"))

    def test_images(self):
        script = read("vmm", "recovery", "mkrecovery.sh")
        for key in set().union(*bench.IMAGES.values()):
            self.assertRegex(script, r"\$\{?%s\b" % key)
        used = {c["IMAGE"] for c in [bench.off(p) for p in bench.OFF] + [c for _, c in bench.steps()]}
        self.assertEqual(used, set(bench.IMAGES) | set(bench.HFS_IMAGES))
        for key in set().union(*bench.HFS_IMAGES.values()):
            self.assertIn("${%s:+%s=$%s}" % (key, key, key), read("vmm", "ci", "mkbase.sh"))
        for block in bench.blocks(6, 3).values():
            self.assertLessEqual(len({bench.configuration(c)["IMAGE"] for c in block}), 5)


MACS = len(bench.blocks(6, 3))


class Table(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = self.tmp.name
        os.environ["BENCH_START"] = os.path.join(self.dir, "start")
        with open(os.environ["BENCH_START"], "w") as f:
            f.write("set=test  # a name\nrounds=6\nrepeats=3\n")
        self.logs = os.path.join(self.dir, "logs")

    def tearDown(self):
        self.tmp.cleanup()

    def lines(self, text):
        return {re.sub(r" \(\d+ failed\)", "", r[1]).strip(): [x.strip() for x in r] for r in (line.strip("|").split("|") for line in text.splitlines() if re.match(r"\| \d+ \|", line))}

    def test_finds_what_was_put_in(self):
        made_up(self.logs, bench.blocks(6, 3))
        text = run("table", self.logs)
        off, rest = text.split("Not in the finished set, added to it")
        tried, add = rest.split("## Added one by one")
        off, tried, add = self.lines(off), self.lines(tried), self.lines(add)
        for rows, width in ((off, 10), (tried, 10), (add, 11)):
            self.assertEqual({len(r) for r in rows.values()}, {width})
        self.assertEqual(json.loads(run("plan", self.logs))["blocks"], [])
        for title, planted in (("Silent serial line", 1.5), ("Page records set up later", 1.2), ("No zeroing of zeros", 0.9), ("Our own process 1, not launchd", 5.0)):
            self.assertAlmostEqual(float(off[title][2]) / 1.25, planted, delta=0.35 * planted, msg=title)
            self.assertEqual(off[title][9], "yes")
        for row in (off["Boot flags 0x49"], off["Network card named by our program"], tried["uvm-start in place of direct-boot.sh"], off["Name lookups without libnetwork"]):
            self.assertAlmostEqual(float(row[2]), 0, delta=0.4, msg=row[1])  # one range in ten misses 0 by chance
        self.assertIn("web yes", off["Network card named by our program"][9])
        self.assertGreater(float(off["Network card named by our program"][6]), 4)
        self.assertIn("web yes", off["Name lookups without libnetwork"][9])
        self.assertAlmostEqual(float(off["Name lookups without libnetwork"][6]), 1.3, delta=0.4)
        for title, planted in (("Direct kernel boot", 8), ("Files asked for ahead", 0.6), ("Trimmed firmware", 6)):
            self.assertAlmostEqual(float(add[title][2]) / 1.25, planted, delta=0.45 * planted + 0.2, msg=title)
        self.assertGreater(float(add["Network card named by our program"][6]), 4)
        self.assertAlmostEqual(float(add["Cache signature in two parts"][5]) / 1.25, seconds(bench.FINISHED), delta=1)
        first = float(re.search(r"\| Recovery as it was .*?\| - \| \| +\| ([\d.]+) \|", text)[1])
        self.assertAlmostEqual(first / 1.25 / seconds(bench.FIRST), 1, delta=0.35)

    def test_missing_and_cut_blocks_run_again(self):
        made_up(self.logs, bench.blocks(6, 3), lose=["off2s1"], cut=["add1-3"])
        self.assertEqual(sorted(json.loads(run("plan", self.logs))["blocks"]), ["add1-3", "off2s1"])
        self.assertIn("Still to run: ", run("table", self.logs))

    def test_the_readme_counts_right(self):
        self.assertIn("takes %d Macs in turn" % MACS, read("vmm", "bench", "README.md"))

    def test_nothing_yet(self):
        os.makedirs(self.logs)
        self.assertEqual(len(json.loads(run("plan", self.logs))["blocks"]), MACS)
        self.assertIn("0 of %d" % MACS, run("table", self.logs))

    def test_another_set_starts_anew(self):
        made_up(self.logs, bench.blocks(6, 3))
        with open(os.environ["BENCH_START"], "w") as f:
            f.write("set=later\n")
        self.assertEqual(len(json.loads(run("plan", self.logs))["blocks"]), MACS)


if __name__ == "__main__":
    unittest.main()
