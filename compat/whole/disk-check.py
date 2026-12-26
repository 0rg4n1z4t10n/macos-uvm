#!/usr/bin/env python3
"""disk-check.py DISK FILES.json MOUNTPOINT: fsck and mount of a base disk on Linux, then every unpacked file that is on it compared by SHA-256, mode and owner."""
import collections, concurrent.futures, hashlib, json, os, stat, subprocess, sys

disk, files, mnt = sys.argv[1], json.load(open(sys.argv[2]))["files"], sys.argv[3]
at = 1 << 20
loop = subprocess.run(["losetup", "-f", "--show", "-o", str(at), "--sizelimit", str(os.path.getsize(disk) - 2 * at), disk], check=True, capture_output=True, text=True).stdout.strip()
# Not with -n: Debian's version then calls every volume with a journal corrupt (test_hostfs.py). It says so if it repairs anything.
r = subprocess.run(["fsck.hfsplus", "-y", "-f", loop], capture_output=True, text=True)
said = r.stdout.strip().splitlines() or r.stderr.splitlines() or ["nothing said"]
print("fsck: exit %d, %s" % (r.returncode, said[-1]))
if r.returncode or "appears to be OK" not in r.stdout or "REPAIRED" in r.stdout:
    print("\n".join(said[:40]))
    sys.exit(1)
os.makedirs(mnt, exist_ok=True)
subprocess.run(["modprobe", "hfsplus"])
subprocess.run(["mount", "-t", "hfsplus", "-o", "ro", loop, mnt], check=True)
KEPT = "System/Volumes/Preboot/Cryptexes/OS/"


def look(path):
    kind, mode, uid, gid, _, size, fact = files[path]
    to = os.path.join(mnt, "System/Cryptexes/OS", path[len(KEPT):]) if path.startswith(KEPT) else os.path.join(mnt, path)
    try:
        s = os.lstat(to)
    except OSError:
        return "missing", path
    if kind == "L":
        return ("same" if stat.S_ISLNK(s.st_mode) and os.readlink(to) == fact else "another link"), path
    if kind == "D":
        return ("same" if stat.S_ISDIR(s.st_mode) else "no folder"), path
    if not stat.S_ISREG(s.st_mode) or s.st_size != size:
        return "another size", path
    with open(to, "rb") as f:
        if hashlib.file_digest(f, "sha256").hexdigest() != fact:
            return "other contents", path
    return ("same" if (s.st_mode & 0o7777, s.st_uid, s.st_gid) == (mode & 0o7777, uid, gid) else "another mode or owner"), path


found = collections.defaultdict(list)
try:
    with concurrent.futures.ThreadPoolExecutor(16) as pool:
        for word, path in pool.map(look, files):
            found[word].append(path)
finally:
    subprocess.run(["umount", mnt])
    subprocess.run(["losetup", "-d", loop])
for word, paths in sorted(found.items(), key=lambda x: -len(x[1])):
    print("%7d %s%s" % (len(paths), word, "" if word == "same" else ": " + ", ".join("%s %d" % x for x in collections.Counter("/".join(p.split("/")[:4]) for p in paths).most_common(12))))
