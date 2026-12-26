"""same.py ONE TWO: what whole-macos.py said of ONE (ONE.json, ONE.facts) against the files in TWO and TWO.facts."""
import concurrent.futures, hashlib, json, os, sys

one, two = sys.argv[1:]


def content(path):
    if os.path.islink(path):
        return os.readlink(path)
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while b := f.read(4 << 20):
            h.update(b)
    return h.hexdigest()


with open(one + ".json") as f:
    said = json.load(f)
files = said["files"]
LIBRARIES = "System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld/"
wanted = {p: v[6] for p, v in files.items() if v[0] != "D"}
wanted.update((LIBRARIES + n, v[1]) for n, v in said["libraries"].items())
there = [os.path.relpath(os.path.join(d, n), two) for d, ds, ns in os.walk(two) for n in ns + [x for x in ds if os.path.islink(os.path.join(d, x))]]
with concurrent.futures.ProcessPoolExecutor() as pool:
    found = dict(zip(there, pool.map(content, [os.path.join(two, p) for p in there], chunksize=256)))
bad = ["missing: " + p for p in wanted if p not in found] + ["too many: " + p for p in found if p not in wanted]
bad += ["other contents: " + p for p in wanted if found.get(p, wanted[p]) != wanted[p]]
facts = []
for name in (one, two):
    with open(name + ".facts", encoding="utf-8", errors="surrogateescape") as f:
        facts.append(sorted(f.read().split("\n")))
bad += ["facts: %r" % line for line in sorted(set(facts[0]) ^ set(facts[1]))]
print("\n".join(bad[:40]))
print("%d files and links, %d facts; %d differences" % (len(wanted), len(facts[0]), len(bad)))
sys.exit(bool(bad))
