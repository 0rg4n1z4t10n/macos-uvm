#!/usr/bin/env python3
"""What each piece of the fast boot is worth (README.md).

  bench.py pieces             the pieces, in both orders, and those without a switch
  bench.py plan LOGS          the blocks still to run, as JSON for the workflow (start holds the settings)
  bench.py block NAME         the block's starts, one a line: position, configuration, start, image, VAR=VALUE...
  bench.py image NAME         mkrecovery.sh's settings for one of the images
  bench.py row BLOCK POS CFG  one start's line for bench.txt, from what lib.sh or agenttrial.sh printed
  bench.py table LOGS         the result, in Markdown

LOGS is a folder with NAME/bench.txt files, or git:DIR for the branches that boot-bench.yml fetched there."""
import glob, json, os, random, re, shlex, statistics, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
LATER = "delay_above_gb=1 max_valid_dma_addr=512"

# The finished set: vmm/ci/direct-boot.sh's settings, written out, with the three pieces that aren't its defaults yet.
FINISHED = {
    "START": "direct", "IMAGE": "hfs", "CPUS": "4", "MEM": "4G", "NETKEY": "1", "DISKDEV": "virtio-blk",
    "BOOT_ARGS": "serial=0 %s keepsyms=1" % LATER, "FRESH_MEMORY": "1", "TRIM": "1", "UVM_VMM_BOOT_FLAGS": "0x49",
    "UVM_VMM_PAGE_CHUNK": "1", "UVM_VMM_PAGES_LATER": "5000",
}
# Images that differ in more than HFS+ are APFS ones, so these are compared with the finished set on APFS.
ON_APFS = {**FINISHED, "IMAGE": "now"}

UNPACK = "System/Library/dyld usr/lib/dyld"
OURS = {"EARLY": "", "JOB": "agent net dns", "INSPECT": "0"}
IMAGES = {
    "now": {**OURS, "PID1": "uvm", "UNCOMPRESS": UNPACK},
    "now-bigsig": {**OURS, "PID1": "uvm", "UNCOMPRESS": UNPACK, "RESIGN": "0"},
    "now-packed": {**OURS, "PID1": "uvm"},
    "init": {**OURS, "PID1": "uvm-init", "UNCOMPRESS": UNPACK},
    "init-bigsig": {**OURS, "PID1": "uvm-init", "UNCOMPRESS": UNPACK, "RESIGN": "0"},
    "init-packed": {**OURS, "PID1": "uvm-init"},
    "launchd-only": {**OURS, "PID1": "", "JOB": "agent", "DISABLE": ".", "UNCOMPRESS": UNPACK},
    "launchd": {**OURS, "PID1": "", "JOB": "agent"},
}

FIRMWARE = {"START": "firmware", "CPUS": "4", "MEM": "4G", "FWNAME": "BHYVE-min", "SMC": "1", "FB": "0",
            "BOOT_ARGS": "serial=0", "NETKEY": "1"}

# Turned off one at a time in the finished set. The first number is the entry in docs/boot-decisions.md.
OFF_SETTINGS = {
    "serial": (6, "Silent serial line", {"BOOT_ARGS": FINISHED["BOOT_ARGS"].replace("serial=0", "serial=3")}),
    "pages": (20, "Page records set up later", {"BOOT_ARGS": "serial=0 keepsyms=1"}),
    "keepsyms": (21, "Symbol table kept (keepsyms)", {"BOOT_ARGS": "serial=0 " + LATER}),
    "fresh": (22, "No zeroing of zeros", {"FRESH_MEMORY": "0"}),
    "trim": (23, "Shorter driver list", {"TRIM": "0"}),
    "virtio": (19, "Disks on virtio", {"DISKDEV": "ahci-hd"}),
    "chunk": (28, "Page records in 16 MB steps", {"UVM_VMM_PAGE_CHUNK": "0"}),
    "later": (29, "Last page records after 5 s", {"UVM_VMM_PAGES_LATER": "0"}),
    "flags": (26, "Boot flags 0x49", {"UVM_VMM_BOOT_FLAGS": "0x79"}),
    "netkey": (14, "Network card named by our program", {"NETKEY": ""}),
    "timer": (17, "Real-time timer thread", {"UVM_VMM_TIMER_THREAD": "ordinary"}),
    "cpus-first": (24, "Processors made first", {"UVM_VMM_LATE_CPUS": "1"}),
    "hfs": (30, "HFS+ root disk", {"IMAGE": "now"}),
    "mem-2g": (32, "4 GB of memory, not 2", {"MEM": "2G"}),
    "cpus-2": (32, "4 processors, not 2", {"CPUS": "2"}),
}
OFF_IMAGES = {
    "static": (27, "Process 1 without libraries", {"IMAGE": "init"}),
    "resign": (11, "Smaller cache signature", {"IMAGE": "now-bigsig"}),
    "unpack": (10, "Library cache unpacked, with 11", {"IMAGE": "now-packed"}),
    "pid1": (4, "Our own process 1, not launchd", {"IMAGE": "launchd-only"}),
    "direct": (12, "Direct kernel boot, not the best firmware", None),
}
OFF = {**OFF_SETTINGS, **OFF_IMAGES}

# Added one by one, in the order they came. FIRST is recovery on 23 December, before any of them.
FIRST = {**FIRMWARE, "IMAGE": "launchd", "FWNAME": "BHYVE", "SMC": "", "FB": "1", "BOOT_ARGS": "serial=3", "NETKEY": ""}
ADD = [
    ("firmware", 7, "Trimmed firmware", {"FWNAME": "BHYVE-min"}),
    ("smc", 9, "The VMM's own SMC", {"SMC": "1"}),
    ("screen", 5, "No screen", {"FB": "0"}),
    ("pid1", 4, "Our own process 1", {"IMAGE": "init-packed"}),
    ("serial", 6, "Silent serial line", {"BOOT_ARGS": "serial=0"}),
    ("unpack", 10, "Library cache unpacked", {"IMAGE": "init-bigsig"}),
    ("direct", 12, "Direct kernel boot", None),
    ("netkey", 14, "Network card named by our program", {"NETKEY": "1"}),
    ("resign", 11, "Smaller cache signature", {"IMAGE": "init"}),
    ("virtio", 19, "Disks on virtio", {"DISKDEV": "virtio-blk"}),
    ("pages", 20, "Page records set up later", {"BOOT_ARGS": "serial=0 " + LATER}),
    ("keepsyms", 21, "Symbol table kept (keepsyms)", {"BOOT_ARGS": FINISHED["BOOT_ARGS"]}),
    ("fresh", 22, "No zeroing of zeros", {"FRESH_MEMORY": "1"}),
    ("static", 27, "Process 1 without libraries", {"IMAGE": "now"}),
    ("flags", 26, "Boot flags 0x49", {"UVM_VMM_BOOT_FLAGS": "0x49"}),
    ("trim", 23, "Shorter driver list", {"TRIM": "1"}),
    ("chunk", 28, "Page records in 16 MB steps", {"UVM_VMM_PAGE_CHUNK": "1"}),
    ("later", 29, "Last page records after 5 s", {"UVM_VMM_PAGES_LATER": "5000"}),
    ("hfs", 30, "HFS+ root disk", {"IMAGE": "hfs"}),
]

NO_SWITCH = [
    (5, "No screen on the direct boot", "`direct-boot.sh` can't add a framebuffer; measured on the firmware path only"),
    (15, "vmnet started beside the VM", "needs a switch for the old order in the VMM's network code"),
    (16, "Disk says it is an SSD", "needs one in `pci_ahci.c`; it matters only with AHCI, so on the firmware path"),
    (17, "Timers not woken when moved back", "part of the timer code; only the real-time thread has a switch"),
    (18, "Guest memory lined up with 2 MB pages", "needs one in `vmm_mem.c`"),
    (25, "Masked interrupt lines and SMC keys read ahead", "needs one each in the VMM's IOAPIC and SMC code"),
    (3, "Early start of our shell", "starts the serial shell, not the agent that the times come from; replaced by our process 1"),
    (13, "Machine ID and settings store", "no boot without them"),
]


def steps():
    """[(name, configuration)], from FIRST to the finished set."""
    config = dict(FIRST)
    out = [("first", config)]
    for name, _, _, change in ADD:
        if name == "direct":
            config = {"START": "direct", "IMAGE": config["IMAGE"], "CPUS": "4", "MEM": "4G", "NETKEY": "", "DISKDEV": "ahci-hd",
                      "BOOT_ARGS": "serial=0", "FRESH_MEMORY": "0", "TRIM": "0", "UVM_VMM_BOOT_FLAGS": "0x79",
                      "UVM_VMM_PAGE_CHUNK": "0", "UVM_VMM_PAGES_LATER": "0"}
        else:
            config = {**config, **change}
        out.append((name, config))
    return out


def off(name):
    if name == "direct":
        return {**FIRMWARE, "IMAGE": "now"}
    return {**(ON_APFS if name in OFF_IMAGES else FINISHED), **OFF[name][2]}


def configuration(name):
    kind, _, rest = name.partition(":")
    if kind == "ref":
        return ON_APFS if rest == "apfs" else FINISHED
    return off(rest) if kind == "off" else dict(steps())[rest]


def groups(items, size):
    return [items[i:i + size] for i in range(0, len(items), size)]


def blocks(rounds, repeats):
    """{block: [configuration name, ...]}: one Mac each, the first start is a warm-up that counts for nothing."""
    out = {}
    names = [name for name, _ in steps()]
    windows = [names[i:i + 4] for i in range(0, len(names) - 1, 3)]
    for r in range(max(rounds, repeats)):
        if r < rounds:
            for ref, pieces, label in (("ref:finished", list(OFF_SETTINGS), "s"), ("ref:apfs", list(OFF_IMAGES), "i")):
                turned = pieces[r % len(pieces):] + pieces[:r % len(pieces)]
                if r % 2:
                    turned.reverse()
                for i, some in enumerate(groups(turned, 5)):
                    out["off%d%s%d" % (r + 1, label, i + 1)] = [ref, ref] + ["off:" + p for p in some] + [ref]
        if r < repeats:
            for i, window in enumerate(windows):
                order = window[::-1] if r % 2 else window
                there = ["add:" + s for s in order]
                turns = there + there[-2::-1] if len(there) > 2 else (there * 4)[:7]
                out["add%d-%d" % (r + 1, i + 1)] = [there[0]] + turns
    return out


def settings():
    s = {"set": "", "rounds": "6", "repeats": "3", "parallel": "2", "where": "macos-15-intel"}
    path = os.environ.get("BENCH_START", os.path.join(HERE, "start"))
    with open(path) as f:
        lines = f.read().splitlines()
    for line in lines:
        line = line.split("#")[0].strip()
        if line:
            key, value = line.split("=", 1)
            if key not in s:
                sys.exit("%s: %s isn't a setting" % (path, key))
            s[key] = value
    if not re.fullmatch(r"[a-z0-9.]+", s["set"]):
        sys.exit("%s: set= needs a name of small letters, digits and dots" % path)
    return s["set"], int(s["rounds"]), int(s["repeats"]), int(s["parallel"]), s["where"]


def texts(logs):
    if logs.startswith("git:"):
        git = ["git", "-C", logs[4:]]
        refs = subprocess.run(git + ["for-each-ref", "--sort=creatordate", "--format=%(refname)", "refs/bench"],
                              capture_output=True, text=True, check=True).stdout.split()
        for ref in refs:
            got = subprocess.run(git + ["show", ref + ":bench.txt"], capture_output=True, text=True)
            if not got.returncode:
                yield got.stdout
    else:
        for path in sorted(glob.glob(os.path.join(logs, "*", "bench.txt"))):
            with open(path) as f:
                yield f.read()


def number(s):
    return None if s == "-" else float(s)


def collect(logs, name):
    """{block: {"starts": {position: (configuration, ready, command, network)}, "host": [...], "mac": ...}} of the finished blocks."""
    done = {}
    for text in texts(logs):
        lines = [line.split() for line in text.splitlines() if line.strip()]
        if not lines or lines[0][:2] != ["BLOCK", name] or lines[-1] != ["DONE"]:
            continue
        starts, host = {}, []
        for line in lines:
            if line[0] == "START":
                starts[int(line[1])] = (line[2],) + tuple(number(x) for x in line[3:6])
            elif line[0] == "HOST":
                host.append([int(x) for x in line[1:]])
        done[lines[0][2]] = {"starts": starts, "host": host, "mac": " ".join(lines[0][3:])}
    return done


def plan(logs):
    name, rounds, repeats, parallel, where = settings()
    done = collect(logs, name)
    todo = [b for b in blocks(rounds, repeats) if b not in done]
    print(json.dumps({"set": name, "parallel": parallel, "where": where, "blocks": todo, "all": len(blocks(rounds, repeats))}))


def interval(values, share=0.9):
    """The middle value, and where it falls in 90 % of re-drawn samples."""
    rnd = random.Random(1)
    mids = sorted(statistics.median(rnd.choices(values, k=len(values))) for _ in range(4000))
    cut = int(len(mids) * (1 - share) / 2)
    return statistics.median(values), mids[cut], mids[-cut - 1]


def verdict(low, high, n):
    if n < 4:
        return "too few boots"
    return "yes" if low > 0 else "makes it slower" if high < 0 else "not clear"


def off_results(done):
    """{piece: [(extra seconds, reference seconds, extra network seconds)]} and {piece: failed starts}, each against the same Mac's reference."""
    found, failed = {}, {}
    for block, data in done.items():
        if not block.startswith("off"):
            continue
        refs = [(pos, s) for pos, s in sorted(data["starts"].items()) if pos > 0 and s[0].startswith("ref:")]

        def at(pos, column):
            points = [(p, s[column]) for p, s in refs if s[column] is not None]
            if not points:
                return None
            (p0, a), (p1, b) = points[0], points[-1]
            return a if p0 == p1 else a + (b - a) * (pos - p0) / (p1 - p0)

        for pos, (config, _, command, network) in data["starts"].items():
            piece = config.partition(":")[2]
            if pos == 0 or not config.startswith("off:"):
                continue
            if command is None:
                failed[piece] = failed.get(piece, 0) + 1
                continue
            ref, net = at(pos, 2), at(pos, 3)
            if ref is not None:
                found.setdefault(piece, []).append((command - ref, ref, None if None in (net, network) else network - net))
    return found, failed


def add_results(done):
    """{step: [seconds saved]}, each from two neighbours on one Mac, {step: [seconds]} and {step: failed starts}.
    A Mac that slows down makes a step look worse on the way there and better on the way back."""
    names = [name for name, _ in steps()]
    found, seen, failed = {}, {}, {}
    for block, data in done.items():
        if not block.startswith("add"):
            continue
        by = {}
        for pos, (config, _, command, _) in sorted(data["starts"].items()):
            step = config.partition(":")[2]
            if pos == 0:
                continue
            if command is None:
                failed[step] = failed.get(step, 0) + 1
            else:
                by.setdefault(step, []).append(command)
                seen.setdefault(step, []).append(command)
        for before, after in zip(names, names[1:]):
            if before in by and after in by:
                for i in range(max(len(by[before]), len(by[after]))):
                    a, b = (by[step][min(i, len(by[step]) - 1)] for step in (before, after))
                    found.setdefault(after, []).append(a - b)
    return found, seen, failed


def table(logs):
    name, rounds, repeats, *_ = settings()
    done, wanted = collect(logs, name), blocks(rounds, repeats)
    known = {b: d for b, d in done.items() if b in wanted}
    print("# What each piece of the fast boot is worth: %s\n" % name)
    print("%d of %d Macs' work is in. Seconds from the start of the VMM to the first command's answer. The range holds the middle value" % (len(known), len(wanted)))
    print("in 90 of 100 re-drawn samples; where it includes 0 the effect isn't clear.\n")

    found, failed = off_results(known)
    refs = {kind: [s[2] for d in known.values() for p, s in d["starts"].items() if p > 0 and s[0] == "ref:" + kind and s[2] is not None]
            for kind in ("finished", "apfs")}
    print("## Turned off one at a time\n")
    for kind, text in (("finished", "The finished set"), ("apfs", "The same on an APFS disk (reference of the last five)")):
        if refs[kind]:
            print("- %s: %.2f s (%.2f to %.2f, %d boots)" % (text, statistics.median(refs[kind]), min(refs[kind]), max(refs[kind]), len(refs[kind])))
    print("\n| Entry | Piece | Slower without it, s | Range | Of the boot | Slower in | Network, s | Counts |\n|---|---|---|---|---|---|---|---|")
    for piece in sorted(OFF, key=lambda p: -statistics.median(x[0] for x in found[p]) if p in found else 99):
        entry, title, _ = OFF[piece]
        if piece not in found:
            print("| %d | %s | - | | | %s | | no boots |" % (entry, title, "%d failed" % failed[piece] if piece in failed else ""))
            continue
        got = found[piece]
        mid, low, high = interval([x[0] for x in got])
        share = statistics.median(100 * x[0] / (x[0] + x[1]) for x in got)
        nets = [x[2] for x in got if x[2] is not None]
        print("| %d | %s | %+.2f | %+.2f to %+.2f | %.0f%% | %d of %d%s | %s | %s |" % (
            entry, title, mid, low, high, share, sum(x[0] > 0 for x in got), len(got),
            ", %d failed" % failed[piece] if piece in failed else "", "%+.2f" % statistics.median(nets) if nets else "",
            verdict(low, high, len(got))))

    found, seen, failed = add_results(known)
    print("\n## Added one by one, in the order they came\n")
    print("Each step is compared with the one before it on the same Mac, before and after in turns. The running time starts at the first step's middle")
    print("value and goes down by each step's saving, so it isn't a time that one Mac showed.\n")
    print("| Entry | Step | Saves, s | Range | Faster in | Time after it, s | Boots seen, s |\n|---|---|---|---|---|---|---|")

    def seen_text(step):
        s = seen.get(step, [])
        return ("%.2f (%.2f to %.2f, %d)" % (statistics.median(s), min(s), max(s), len(s)) if s else "") + (
            ", %d failed" % failed[step] if step in failed else "")

    running = statistics.median(seen["first"]) if "first" in seen else None
    print("| | Recovery as it was | | | | %s | %s |" % ("%.2f" % running if running else "-", seen_text("first")))
    for step, entry, title, _ in ADD:
        if step not in found:
            running = None
            print("| %d | %s | - | | | - | %s |" % (entry, title, seen_text(step)))
            continue
        got = found[step]
        mid, low, high = interval(got)
        running = running - mid if running is not None else None
        print("| %d | %s | %.2f | %.2f to %.2f | %d of %d | %s | %s |" % (
            entry, title, mid, low, high, sum(x > 0 for x in got), len(got), "%.2f" % running if running is not None else "-", seen_text(step)))

    print("\n## Not in these tables\n")
    for entry, title, why in NO_SWITCH:
        print("- %s (entry %d): %s" % (title, entry, why))
    slow = [(b, d) for b, d in known.items() if len(d["host"]) == 2 and any(y > 1.3 * x for x, y in zip(*d["host"]))]
    print("\n## The Macs\n\nFirst touch of 1 GB, filling it, 300 million multiply-adds and reading 512 MB, in ms, before and after the starts.\n")
    print("| Block | Mac | Before | After |\n|---|---|---|---|")
    for block, d in known.items():
        print("| %s | %s | %s |" % (block, d["mac"], " | ".join(" ".join(map(str, h)) for h in (d["host"] + [[], []])[:2])))
    if slow:
        print("\nMore than 30%% slower at the end than at the start: %s." % ", ".join(b for b, _ in slow))
    missing = [b for b in wanted if b not in done]
    if missing:
        print("\nStill to run: %s." % ", ".join(missing))


def show_pieces():
    print("Turned off one at a time:")
    for piece, (entry, title, _) in OFF.items():
        base = ON_APFS if piece in OFF_IMAGES else FINISHED
        change = off(piece)
        print("  %-10s entry %-3d %-45s %s" % (piece, entry, title, " ".join("%s=%r" % (k, v) for k, v in change.items() if base.get(k) != v)))
    print("Added one by one:")
    before = {}
    for (step, config), (_, entry, title, _) in zip(steps(), [("first", 0, "Recovery as it was", None)] + ADD):
        print("  %-10s entry %-3d %-45s %s" % (step, entry, title, " ".join("%s=%r" % (k, v) for k, v in config.items() if before.get(k) != v)))
        before = config
    print("No switch:")
    for entry, title, why in NO_SWITCH:
        print("  entry %-3d %s: %s" % (entry, title, why))


def show_block(name):
    every = blocks(20, 20)
    if name not in every:
        sys.exit("no block %s" % name)
    for pos, config in enumerate(every[name]):
        values = dict(configuration(config))
        print(" ".join([str(pos), config, values.pop("START"), values.pop("IMAGE")] + [shlex.quote("%s=%s" % kv) for kv in values.items()]))


def row(block, pos, config):
    """lib.sh's line has the ready and the command time, agenttrial.sh's three more before them."""
    ready = command = network = "-"
    for line in sys.stdin:
        if not line.startswith("ROW ") or "|" not in line:
            continue
        ready, command = line.split("|")[0].split()[-2:]
        marks = dict(re.findall(r"\b(services|net) ([\d.]+)", line.split("|", 1)[1]))
        if len(marks) == 2:
            network = "%.2f" % (float(marks["net"]) - float(marks["services"]))
    print("START", pos, config, ready, command, network)


def main():
    command, *rest = sys.argv[1:] or [""]
    if command == "pieces" and not rest:
        show_pieces()
    elif command == "plan" and len(rest) == 1:
        plan(*rest)
    elif command == "block" and len(rest) == 1:
        show_block(*rest)
    elif command == "image" and len(rest) == 1:
        print(" ".join(shlex.quote("%s=%s" % kv) for kv in IMAGES[rest[0]].items()))
    elif command == "row" and len(rest) == 3:
        row(*rest)
    elif command == "table" and len(rest) == 1:
        table(*rest)
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
