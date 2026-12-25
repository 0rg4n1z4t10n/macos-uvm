#!/usr/bin/env python3
"""What each piece of the fast boot is worth (README.md).

  bench.py pieces             the pieces, in both orders, and those without a switch
  bench.py plan LOGS          the blocks still to run, as JSON for the workflow (start holds the settings)
  bench.py block NAME         the block's starts, one a line: position, configuration, start, image, VAR=VALUE...
  bench.py image NAME         mkrecovery.sh's settings for one of the images
  bench.py row POS CFG WEB    one start's line for bench.txt, from what lib.sh or agenttrial.sh printed and run.sh's WEB file
  bench.py table LOGS         the result, in Markdown

LOGS is a folder with NAME/bench.txt files, or git:DIR for the branches that boot-bench.yml fetched there."""
import glob, json, os, random, re, shlex, statistics, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
LATER = "delay_above_gb=1 max_valid_dma_addr=512"
OLD_ARGS = " uvm.fork=0 uvm.warm=0"
BEFORE_PRODUCT = "serial=0 %s keepsyms=1" % LATER
# The kernel thread's product setup (42). An empty value turns one off: direct-boot.sh sets them when they are missing.
PRODUCT = {
    "UVM_VMM_KEXTS": os.path.join(HERE, "..", "kernel", "sets", "product.txt"), "UVM_VMM_LINKEDIT": "0", "UVM_VMM_LOWMEM": "512",
    "UVM_VMM_SET": "vm_page_bucket_count=131072,preheat_min_bytes=32768:262144", "UVM_VMM_FAST_IPI": "1", "UVM_VMM_READ_NOW": "128",
    "UVM_VMM_PAGES_LATER": "5000", "UVM_VMM_PAGES_PRIORITY": "20",
}
# Six smaller cuts in the kernel's start (46), the boot arguments' part in FINISHED.
CUTS = {"UVM_VMM_CLOCK_LATER": "1", "UVM_VMM_KEEP_KLD": "1", "UVM_VMM_FRESH_PANIC": "1", "UVM_VMM_WHOLE_NEST": "1"}

# The finished set: vmm/ci/direct-boot.sh's defaults, written out, on mkbase.sh's disk.
FINISHED = {
    "START": "direct", "IMAGE": "hfs", "CPUS": "4", "MEM": "4G", "NETKEY": "1", "DISKDEV": "virtio-blk",
    "BOOT_ARGS": "serial=0 delay_above_gb=1 nbuf=1024 lq_nslots=2", "FRESH_MEMORY": "1", "TRIM": "1", "UVM_VMM_BOOT_FLAGS": "0x49",
    "UVM_VMM_PAGE_CHUNK": "1", "UVM_VMM_CACHE_LATER": "1", "UVM_VMM_AMFI": "0", **PRODUCT, **CUTS,
}


def one_part(image):
    """The library cache with one signature, as before 47, which the kernel may check from the start."""
    return {"IMAGE": image, "UVM_VMM_CACHE_LATER": "0"}


# The VMM's ways of before, each with a switch. The VMM only looks whether they are set, so None in a change takes one out.
OLD_WAYS = {
    "UVM_VMM_MEM_UNALIGNED": "1", "UVM_VMM_AHCI_ROTATING": "1", "UVM_VMM_TIMER_THREAD": "ordinary", "UVM_VMM_TIMER_SIGNAL": "always",
    "UVM_VMM_VMNET_WAIT": "1", "UVM_VMM_IOAPIC_ALWAYS": "1", "UVM_VMM_SMC_LATE": "1", "UVM_VMM_LATE_CPUS": "1", "PAUSE_EXIT": "1",
}
# Images that differ in more than HFS+ are APFS ones, so these are compared with the finished set on APFS.
ON_APFS = {**FINISHED, **one_part("now")}

UNPACK = "System/Library/dyld usr/lib/dyld"
OURS = {"EARLY": "", "JOB": "agent net dns", "INSPECT": "0"}
IMAGES = {
    "now": {**OURS, "PID1": "uvm", "UNCOMPRESS": UNPACK},
    "now-bigsig": {**OURS, "PID1": "uvm", "UNCOMPRESS": UNPACK, "RESIGN": "0"},
    "now-packed": {**OURS, "PID1": "uvm"},
    "now-before": {**OURS, "PID1": "uvm", "UNCOMPRESS": UNPACK, "CACHE_HASHES": "all"},
    "init": {**OURS, "PID1": "uvm-init", "UNCOMPRESS": UNPACK},
    "init-before": {**OURS, "PID1": "uvm-init", "UNCOMPRESS": UNPACK, "CACHE_HASHES": "all"},
    "init-bigsig": {**OURS, "PID1": "uvm-init", "UNCOMPRESS": UNPACK, "RESIGN": "0"},
    "init-packed": {**OURS, "PID1": "uvm-init"},
    "launchd-only": {**OURS, "PID1": "", "JOB": "agent", "DISABLE": ".", "UNCOMPRESS": UNPACK},
    "launchd": {**OURS, "PID1": "", "JOB": "agent"},
}

# mkbase.sh's settings. "before" is before entry 43, "one" before 47.
OLD_LIST = {"WARM": os.path.join(HERE, "..", "kernel", "sets", "warm-before.txt")}
OLD_HASHES = {"CACHE_HASHES": "all"}
HFS_IMAGES = {
    "hfs": {}, "hfs-libnetwork": {"LIBNETWORK": "1"}, "hfs-hashes": {"CACHE_HASHES": "all,later"}, "hfs-list": OLD_LIST,
    "hfs-one": {"CACHE_HASHES": "code"}, "hfs-one-list": {"CACHE_HASHES": "code", **OLD_LIST},
    "hfs-before": {**OLD_HASHES, **OLD_LIST}, "hfs-before-libnetwork": {**OLD_HASHES, **OLD_LIST, "LIBNETWORK": "1"},
}

FIRMWARE = {"START": "firmware", "CPUS": "4", "MEM": "4G", "FWNAME": "BHYVE-min", "SMC": "1", "FB": "0",
            "BOOT_ARGS": "serial=0", "NETKEY": "1"}

# Turned off one at a time in the finished set. The first number is the entry in docs/boot-decisions.md.
OFF_SETTINGS = {
    "serial": (6, "Silent serial line", {"BOOT_ARGS": FINISHED["BOOT_ARGS"].replace("serial=0", "serial=3")}),
    "pages": (20, "Page records set up later", {"BOOT_ARGS": "serial=0 nbuf=1024 lq_nslots=2"}),
    "keepsyms": (21, "Symbol table left out, fixups by the VMM", {"BOOT_ARGS": FINISHED["BOOT_ARGS"] + " keepsyms=1", "UVM_VMM_LINKEDIT": ""}),
    "fresh": (22, "No zeroing of zeros", {"FRESH_MEMORY": "0"}),
    "trim": (23, "Shorter driver list", {"TRIM": "0"}),
    "virtio": (19, "Disks on virtio", {"DISKDEV": "ahci-hd"}),
    "chunk": (28, "Page records in 16 MB steps", {"UVM_VMM_PAGE_CHUNK": "0"}),
    "flags": (26, "Boot flags 0x49", {"UVM_VMM_BOOT_FLAGS": "0x79"}),
    "netkey": (14, "Network card named by our program", {"NETKEY": ""}),
    "timer-thread": (17, "Real-time timer thread", {"UVM_VMM_TIMER_THREAD": "ordinary"}),
    "timer-signal": (17, "Timers not woken when moved back", {"UVM_VMM_TIMER_SIGNAL": "always"}),
    "aligned": (18, "Memory lined up with 2 MB pages", {"UVM_VMM_MEM_UNALIGNED": "1"}),
    "vmnet": (15, "vmnet started beside the VM", {"UVM_VMM_VMNET_WAIT": "1"}),
    "stops": (25, "Fewer stops before the disk", {"UVM_VMM_IOAPIC_ALWAYS": "1", "UVM_VMM_SMC_LATE": "1"}),
    "screen": (5, "No screen", {"FB": "1"}),
    "cpus-first": (24, "Processors made first", {"UVM_VMM_LATE_CPUS": "1"}),
    "hfs": (30, "HFS+ root disk, with 47", one_part("now")),
    "fork": (37, "Services as copies of process 1", {"BOOT_ARGS": FINISHED["BOOT_ARGS"] + " uvm.fork=0"}),
    "warm": (37, "Files asked for ahead", {"BOOT_ARGS": FINISHED["BOOT_ARGS"] + " uvm.warm=0"}),
    "lookups": (38, "Name lookups without libnetwork", {"IMAGE": "hfs-libnetwork"}),
    "mem-2g": (32, "4 GB of memory, not 2", {"MEM": "2G"}),
    "cpus-2": (32, "4 processors, not 2", {"CPUS": "2"}),
    "kexts": (42, "132 kexts left out", {"UVM_VMM_KEXTS": ""}),
    "lowmem": (42, "Page records for 512 MB at the start", {"BOOT_ARGS": FINISHED["BOOT_ARGS"] + " max_valid_dma_addr=512", "UVM_VMM_LOWMEM": ""}),
    "set": (42, "Fewer page buckets, reads of 256 KB", {"UVM_VMM_SET": ""}),
    "fast-ipi": (42, "Quicker calls between processors", {"UVM_VMM_FAST_IPI": ""}),
    "read-now": (42, "Disk reads of 128 KB at once", {"UVM_VMM_READ_NOW": ""}),
    "pages-later": (42, "The rest of the page records 5 s on, by a thread that gives way", {"UVM_VMM_PAGES_LATER": "", "UVM_VMM_PAGES_PRIORITY": ""}),
    "pause": (40, "No exit at each PAUSE", {"PAUSE_EXIT": "1"}),
    "hashes": (43, "Cache hashes for the code only", {"IMAGE": "hfs-hashes"}),
    "list": (43, "Only used pages read ahead", {"IMAGE": "hfs-list"}),
    "parts": (47, "Cache signature in two parts", one_part("hfs-one")),
    "nbuf": (42, "Few disk buffers at the start", {"BOOT_ARGS": FINISHED["BOOT_ARGS"].replace(" nbuf=1024", "")}),
    "clock": (46, "No wait for the clock, the start's code kept", {"UVM_VMM_CLOCK_LATER": "", "UVM_VMM_KEEP_KLD": ""}),
    "panic": (46, "No zeroing of the memory for a panic", {"UVM_VMM_FRESH_PANIC": ""}),
    "nest": (46, "No page tables for an unused region", {"UVM_VMM_WHOLE_NEST": ""}),
    "logs": (46, "Two log buffers a processor", {"BOOT_ARGS": FINISHED["BOOT_ARGS"].replace(" lq_nslots=2", "")}),
    "nbuf-1024": (46, "1,024 disk buffers at the start, not 2,048", {"BOOT_ARGS": FINISHED["BOOT_ARGS"].replace("nbuf=1024", "nbuf=2048")}),
    "amfi": (48, "No code signing driver", {"UVM_VMM_AMFI": "1"}),
}
OFF_IMAGES = {
    "static": (27, "Process 1 without libraries", {"IMAGE": "init"}),
    "resign": (11, "Smaller cache signature, with 43", {"IMAGE": "now-bigsig"}),
    "unpack": (10, "Library cache unpacked, with 11", {"IMAGE": "now-packed"}),
    "pid1": (4, "Our own process 1, not launchd", {"IMAGE": "launchd-only"}),
    "direct": (12, "Direct kernel boot, not the best firmware", None),
}
OFF = {**OFF_SETTINGS, **OFF_IMAGES}
# Not in the finished set: each is added to it in the same rounds.
TRY = {"program": (39, "uvm-start in place of direct-boot.sh", {"START": "program"})}

# Added one by one, in the order they came. FIRST is recovery on 23 December, before any of them.
FIRST = {**FIRMWARE, "IMAGE": "launchd", "FWNAME": "BHYVE", "SMC": "", "FB": "1", "BOOT_ARGS": "serial=3" + OLD_ARGS, "NETKEY": "", **OLD_WAYS}
ADD = [
    ("firmware", 7, "Trimmed firmware", {"FWNAME": "BHYVE-min"}),
    ("smc", 9, "The VMM's own SMC", {"SMC": "1"}),
    ("screen", 5, "No screen", {"FB": "0"}),
    ("pid1", 4, "Our own process 1", {"IMAGE": "init-packed"}),
    ("serial", 6, "Silent serial line", {"BOOT_ARGS": "serial=0" + OLD_ARGS}),
    ("unpack", 10, "Library cache unpacked", {"IMAGE": "init-bigsig"}),
    ("direct", 12, "Direct kernel boot", None),
    ("netkey", 14, "Network card named by our program", {"NETKEY": "1"}),
    ("aligned", 18, "Memory lined up with 2 MB pages", {"UVM_VMM_MEM_UNALIGNED": None}),
    ("ssd", 16, "Disk says it is an SSD", {"UVM_VMM_AHCI_ROTATING": None}),
    ("timers", 17, "Timers on time", {"UVM_VMM_TIMER_THREAD": None, "UVM_VMM_TIMER_SIGNAL": None}),
    ("resign", 11, "Smaller cache signature", {"IMAGE": "init-before"}),
    ("virtio", 19, "Disks on virtio", {"DISKDEV": "virtio-blk"}),
    ("pages", 20, "Page records set up later", {"BOOT_ARGS": "serial=0 " + LATER + OLD_ARGS}),
    ("keepsyms", 21, "Symbol table kept (keepsyms)", {"BOOT_ARGS": BEFORE_PRODUCT + OLD_ARGS}),
    ("fresh", 22, "No zeroing of zeros", {"FRESH_MEMORY": "1"}),
    ("static", 27, "Process 1 without libraries", {"IMAGE": "now-before"}),
    ("flags", 26, "Boot flags 0x49", {"UVM_VMM_BOOT_FLAGS": "0x49"}),
    ("vmnet", 15, "vmnet started beside the VM", {"UVM_VMM_VMNET_WAIT": None}),
    ("stops", 25, "Fewer stops before the disk", {"UVM_VMM_IOAPIC_ALWAYS": None, "UVM_VMM_SMC_LATE": None}),
    ("cpus-first", 24, "Processors made first", {"UVM_VMM_LATE_CPUS": None}),
    ("trim", 23, "Shorter driver list", {"TRIM": "1"}),
    ("chunk", 28, "Page records in 16 MB steps", {"UVM_VMM_PAGE_CHUNK": "1"}),
    ("hfs", 30, "HFS+ root disk", {"IMAGE": "hfs-before-libnetwork"}),
    ("fork", 37, "Services as copies of process 1", {"BOOT_ARGS": BEFORE_PRODUCT + " uvm.warm=0"}),
    ("warm", 37, "Files asked for ahead", {"BOOT_ARGS": BEFORE_PRODUCT}),
    ("lookups", 38, "Name lookups without libnetwork", {"IMAGE": "hfs-before"}),
    ("pause", 40, "No exit at each PAUSE", {"PAUSE_EXIT": None}),
    ("product", 42, "The kernel thread's product setup", {"BOOT_ARGS": "serial=0 delay_above_gb=1 nbuf=2048", **PRODUCT}),
    ("hashes", 43, "Cache hashes for the code only", {"IMAGE": "hfs-one-list"}),
    ("list", 43, "Only used pages read ahead", {"IMAGE": "hfs-one"}),
    ("cuts", 46, "Six smaller cuts in the kernel's start", {**CUTS, "BOOT_ARGS": FINISHED["BOOT_ARGS"]}),
    ("parts", 47, "Cache signature in two parts", {"IMAGE": "hfs", "UVM_VMM_CACHE_LATER": "1"}),
    ("amfi", 48, "No code signing driver", {"UVM_VMM_AMFI": "0"}),
]

LEFT_OUT = [
    (3, "Early start of our shell", "starts the serial shell, not the agent that the times come from; replaced by our process 1"),
    (13, "Machine ID and settings store", "no boot without them"),
    (16, "Disk says it is an SSD", "only among the steps: the finished set's disk is on virtio, which it doesn't touch"),
    (41, "Interrupt routes for slots 9 to 30", "not for speed: a VM with more than two disks needs them"),
    (45, "The kernel kept ready for the next start", "off, as two of GitHub's Macs were lost around its starts; to be tried on a Mac of one's own"),
    (44, "The agent starts bash itself", "only for shell commands, and the first command here is none; it has no switch"),
]

# Not a default yet, and not measured here: (entry, title, how the finished set changes for the pair's other side, what it waits for). Once it is
# one, it goes into FINISHED if a setting turns it on, and into OFF_SETTINGS and ADD.
WAITING = [
    (49, "Library code without a hash yet ends no program", {"UVM_VMM_KILL_UNSIGNED": "1"}, "ten more clean starts, its timing and the merge of claude/guest-init-zojnqy"),
    (50, "Guest memory from the Mac's 2 MB pages", {"UVM_VMM_MEM": "blocks", "UVM_VMM_MEM_KEEPER": "1"}, "more starts and Macs. It needs uvm-mem started first, on a Mac that has just come up"),
    (51, "No slide added to the kexts' headers", {"UVM_VMM_SLIDE": "0"}, "its timing (live 546 and 547)"),
    (51, "No search for Apple's own hypervisor", {"BOOT_ARGS": FINISHED["BOOT_ARGS"] + " hcalls=0"}, "its timing (live 546 and 547)"),
    (51, "The kernel's first time from the VMM", {"UVM_VMM_CLOCK_ASK": "1"}, "its timing (live 546 and 547)"),
]


def apply(config, change):
    return {k: v for k, v in {**config, **change}.items() if v is not None}


def steps():
    """[(name, configuration)], from FIRST to the finished set."""
    config = dict(FIRST)
    out = [("first", config)]
    for name, _, _, change in ADD:
        if name == "direct":
            config = {"START": "direct", "IMAGE": config["IMAGE"], "CPUS": "4", "MEM": "4G", "NETKEY": "", "DISKDEV": "ahci-hd",
                      "BOOT_ARGS": "serial=0" + OLD_ARGS, "FRESH_MEMORY": "0", "TRIM": "0", "UVM_VMM_BOOT_FLAGS": "0x79",
                      "UVM_VMM_PAGE_CHUNK": "0", "UVM_VMM_CACHE_LATER": "0", "UVM_VMM_AMFI": "1", **OLD_WAYS, **dict.fromkeys({**PRODUCT, **CUTS}, "")}
        else:
            config = apply(config, change)
        out.append((name, config))
    return out


def off(name):
    if name == "direct":
        return {**FIRMWARE, "IMAGE": "now"}
    return apply(ON_APFS if name in OFF_IMAGES else FINISHED, OFF[name][2])


def configuration(name):
    kind, _, rest = name.partition(":")
    if kind == "ref":
        return ON_APFS if rest == "apfs" else FINISHED
    if kind == "try":
        return apply(FINISHED, TRY[rest][2])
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
            for ref, pieces, label in (("ref:finished", ["off:" + p for p in OFF_SETTINGS] + ["try:" + p for p in TRY], "s"), ("ref:apfs", ["off:" + p for p in OFF_IMAGES], "i")):
                turned = pieces[3 * r % len(pieces):] + pieces[:3 * r % len(pieces)]
                if r % 2:
                    turned.reverse()
                for i, some in enumerate(groups(turned, 5)):
                    out["off%d%s%d" % (r + 1, label, i + 1)] = [ref, ref] + some + [ref]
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
    """{block: {"starts": {position: (configuration, ready, command, lookup, web)}, "host": [...], "mac": ...}} of the finished blocks."""
    done = {}
    for text in texts(logs):
        lines = [line.split() for line in text.splitlines() if line.strip()]
        if not lines or lines[0][:2] != ["BLOCK", name] or lines[-1] != ["DONE"]:
            continue
        starts, host = {}, []
        for line in lines:
            if line[0] == "START":
                starts[int(line[1])] = (line[2],) + tuple(number(x) for x in line[3:7])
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


COMMAND, LOOKUP, WEB = 2, 3, 4


def off_results(done, column):
    """{configuration: [(extra seconds, reference seconds)]}, each against the same Mac's reference."""
    found = {}
    for block, data in done.items():
        if not block.startswith("off"):
            continue
        points = [(pos, s[column]) for pos, s in sorted(data["starts"].items()) if pos > 0 and s[0].startswith("ref:") and s[column] is not None]
        if not points:
            continue
        (p0, a), (p1, b) = points[0], points[-1]
        for pos, start in data["starts"].items():
            if pos > 0 and not start[0].startswith("ref:") and start[column] is not None:
                ref = a if p0 == p1 else a + (b - a) * (pos - p0) / (p1 - p0)
                found.setdefault(start[0], []).append((start[column] - ref, ref))
    return found


def add_results(done, column):
    """{step: [(seconds before, seconds after)]}, each from two neighbours on one Mac, and {step: [seconds]}.
    A Mac that slows down makes a step look worse on the way there and better on the way back."""
    names = [name for name, _ in steps()]
    found, seen = {}, {}
    for block, data in done.items():
        if not block.startswith("add"):
            continue
        by = {}
        for pos, start in sorted(data["starts"].items()):
            if pos > 0 and start[column] is not None:
                step = start[0].partition(":")[2]
                by.setdefault(step, []).append(start[column])
                seen.setdefault(step, []).append(start[column])
        for before, after in zip(names, names[1:]):
            if before in by and after in by:
                for i in range(max(len(by[before]), len(by[after]))):
                    a, b = (by[step][min(i, len(by[step]) - 1)] for step in (before, after))
                    found.setdefault(after, []).append((a, b))
    return found, seen


def running_times(found, seen, finished):
    """{step: seconds}, from the finished set back: Macs differ too much in speed to add up seconds, so each step counts by its ratio."""
    last = finished + seen.get(ADD[-1][0], [])
    if not last:
        return {}
    names = [name for name, _ in steps()]
    out = {names[-1]: statistics.median(last)}
    for before, after in reversed(list(zip(names, names[1:]))):
        if after not in found:
            break
        out[before] = out[after] * statistics.median(a / b for a, b in found[after])
    return out


def failures(done):
    failed = {}
    for data in done.values():
        for pos, start in data["starts"].items():
            if pos > 0 and start[COMMAND] is None:
                failed[start[0]] = failed.get(start[0], 0) + 1
    return failed


def cells(values, sign="+"):
    """Middle value, range and how many are above 0, as three cells."""
    if not values:
        return "- | | "
    mid, low, high = interval(values)
    return ("%" + sign + ".2f | %" + sign + ".2f to %" + sign + ".2f | %d of %d") % (mid, low, high, sum(v > 0 for v in values), len(values))


def spread(values):
    return "%.2f (%.2f to %.2f, %d)" % (statistics.median(values), min(values), max(values), len(values)) if values else "-"


def off_table(pieces, kind, command, web, failed, sign):
    def order(piece):
        got = command.get(kind + piece)
        return (0, -sign * statistics.median(x[0] for x in got)) if got else (1, 0)

    for piece in sorted(pieces, key=order):
        entry, title, _ = pieces[piece]
        got, webs = command.get(kind + piece, []), web.get(kind + piece, [])
        share = "%.0f%%" % statistics.median(100 * x[0] / (x[0] + x[1]) for x in got) if got and sign > 0 else ""
        verdicts = [verdict(*interval([sign * x[0] for x in v])[1:], len(v)) if v else "-" for v in (got, webs)]
        print("| %d | %s%s | %s | %s | %s | %s |" % (
            entry, title, " (%d failed)" % failed[kind + piece] if kind + piece in failed else "", cells([sign * x[0] for x in got]), share,
            cells([sign * x[0] for x in webs]), ", ".join(dict.fromkeys(verdicts)) if verdicts[0] == verdicts[1] else "%s; web %s" % tuple(verdicts)))


def table(logs):
    name, rounds, repeats, *_ = settings()
    done, wanted = collect(logs, name), blocks(rounds, repeats)
    known = {b: d for b, d in done.items() if b in wanted}
    failed = failures(known)
    print("# What each piece of the fast boot is worth: %s\n" % name)
    print("%d of %d Macs' work is in. Seconds from the start of the VMM: to the first command's answer, and to the first answer from a web server," % (len(known), len(wanted)))
    print("asked for by name right after that command. The range holds the middle value in 90 of 100 re-drawn samples; where it includes 0 the effect isn't clear.\n")

    print("## Turned off one at a time\n")
    print("| | First command | First name found | Web answer |\n|---|---|---|---|")
    for kind, text in (("finished", "The finished set"), ("apfs", "The same on an APFS disk, compared with the last pieces")):
        starts = [s for d in known.values() for p, s in d["starts"].items() if p > 0 and s[0] == "ref:" + kind]
        print("| %s | %s |" % (text, " | ".join(spread([s[c] for s in starts if s[c] is not None]) for c in (COMMAND, LOOKUP, WEB))))
    command, web = off_results(known, COMMAND), off_results(known, WEB)
    head = "| Range | %s in | %sWeb answer, s | Range | %s in | Counts |\n|---|---|---|---|---|---|---|---|---|%s"
    print("\n| Entry | Piece | Slower without it, s " + head % ("Slower", "Of the boot | ", "Slower", "---|"))
    off_table(OFF_SETTINGS, "off:", command, web, failed, 1)
    off_table(OFF_IMAGES, "off:", command, web, failed, 1)
    print("\nNot in the finished set, added to it:\n")
    print("| Entry | Piece | Saves, s " + head % ("Faster", "| ", "Faster", "---|"))
    off_table(TRY, "try:", command, web, failed, -1)

    (found, seen), (web_found, web_seen) = add_results(known, COMMAND), add_results(known, WEB)
    print("\n## Added one by one, in the order they came\n")
    print("Each step is compared with the one before it on the same Mac, before and after in turns. The time after a step is worked out from the")
    print("finished set's time back, by how many times faster each step made the same Mac, so it isn't a time that one Mac showed.\n")
    print("| Entry | Step | Saves, s | Range | Faster in | Time after it, s | Web: saves, s | Range | Faster in | Web answer after it, s | Boots seen, s |")
    print("|---|---|---|---|---|---|---|---|---|---|---|")
    refs = [[start[c] for d in known.values() for p, start in d["starts"].items() if p > 0 and start[0] == "ref:finished" and start[c] is not None]
            for c in (COMMAND, WEB)]
    running = [running_times(found, seen, refs[0]), running_times(web_found, web_seen, refs[1])]
    for step, entry, title, _ in [("first", "", "Recovery as it was", None)] + ADD:
        after = ["%.2f" % x[step] if step in x else "-" for x in running]
        saved = [cells([a - b for a, b in x.get(step, [])], "") for x in (found, web_found)]
        print("| %s | %s%s | %s | %s | %s | %s | %s |" % (
            entry, title, " (%d failed)" % failed["add:" + step] if "add:" + step in failed else "",
            saved[0], after[0], saved[1], after[1], spread(seen.get(step, []))))

    print("\n## Not in these tables\n")
    for entry, title, why in LEFT_OUT:
        print("- %s (entry %d): %s" % (title, entry, why))
    for entry, title, _, why in WAITING:
        print("- %s (entry %d): not a default yet, waits for %s" % (title, entry, why))
    print("\n## The Macs\n\nFirst touch of 1 GB, filling it, 300 million multiply-adds and reading 512 MB, in ms, before and after the starts.\n")
    print("| Block | Mac | Before | After |\n|---|---|---|---|")
    for block, d in known.items():
        print("| %s | %s | %s |" % (block, d["mac"], " | ".join(" ".join(map(str, h)) for h in (d["host"] + [[], []])[:2])))
    slow = [b for b, d in known.items() if len(d["host"]) == 2 and any(y > 1.3 * x for x, y in zip(*d["host"]))]
    if slow:
        print("\nMore than 30%% slower at the end than at the start: %s." % ", ".join(slow))
    missing = [b for b in wanted if b not in done]
    if missing:
        print("\nStill to run: %s." % ", ".join(missing))


def changes(config, base):
    return " ".join(["%s=%r" % kv for kv in config.items() if base.get(kv[0]) != kv[1]] + ["without " + k for k in base if k not in config])


def show_pieces():
    line = "  %-12s entry %-3s %-42s %s"
    print("Turned off one at a time:")
    for piece, (entry, title, _) in OFF.items():
        print(line % (piece, entry, title, changes(off(piece), ON_APFS if piece in OFF_IMAGES else FINISHED)))
    print("Added to the finished set:")
    for piece, (entry, title, _) in TRY.items():
        print(line % (piece, entry, title, changes(configuration("try:" + piece), FINISHED)))
    print("Added one by one:")
    before = {}
    for (step, config), (_, entry, title, _) in zip(steps(), [("first", "-", "Recovery as it was", None)] + ADD):
        print(line % (step, entry, title, changes(config, before)))
        before = config
    print("Left out:")
    for entry, title, why in LEFT_OUT:
        print("  entry %-3d %s: %s" % (entry, title, why))
    print("Later steps, not a default yet:")
    for entry, title, change, why in WAITING:
        print("  entry %-3d %s (%s): waits for %s" % (entry, title, changes(change, {}), why))


def show_block(name):
    every = blocks(20, 20)
    if name not in every:
        sys.exit("no block %s" % name)
    for pos, config in enumerate(every[name]):
        values = dict(configuration(config))
        print(" ".join([str(pos), config, values.pop("START"), values.pop("IMAGE")] + [shlex.quote("%s=%s" % kv) for kv in values.items()]))


def row(pos, config, web):
    """lib.sh's line has the ready and the command time and one from the VMM's own start, agenttrial.sh's has three times before the two."""
    ready = command = "-"
    for line in sys.stdin:
        if line.startswith("ROW ") and "|" in line:
            times = line.split("|")[0].split()[2:]
            ready, command = times[:2] if len(times) == 3 else times[-2:]
    marks = {}
    if os.path.exists(web):
        with open(web) as f:
            marks = dict(line.split() for line in f)
    print("START", pos, config, ready, command, marks.get("lookup", "-"), marks.get("answer", "-"))


def main():
    command, *rest = sys.argv[1:] or [""]
    if command == "pieces" and not rest:
        show_pieces()
    elif command == "plan" and len(rest) == 1:
        plan(*rest)
    elif command == "block" and len(rest) == 1:
        show_block(*rest)
    elif command == "image" and len(rest) == 1:
        print(" ".join(shlex.quote("%s=%s" % kv) for kv in {**IMAGES, **HFS_IMAGES}[rest[0]].items()))
    elif command == "row" and len(rest) == 3:
        row(*rest)
    elif command == "table" and len(rest) == 1:
        table(*rest)
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
