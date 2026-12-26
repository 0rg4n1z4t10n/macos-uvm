#!/usr/bin/env python3
"""whole-macos.py VERSION|BUILD|ADDRESS DIR [--small|--sum] [--signed]: all files of a macOS for an Intel Mac, 11 to 26, out of Apple's whole update, as folders under DIR.

Reads only the parts of the update that hold them, straight from Apple's server, and unpacks as it reads. The library cache goes where the running system has it:
System/Library/dyld in 11 and 12, System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld from 13 on. Caches for other processors are left out.
--small leaves out what vmm/hostbase/base-spec.sh's "small" doesn't take. --sum keeps nothing and only makes the hash. --signed compares all of it with the hashes that Apple signed (signed_list.py). Needs no root: every file belongs to the caller and can be read, and nothing of it runs here with
another user's rights. DIR.facts has the real modes, owners and flags, in the form that hostfs takes ("facts"). DIR.json says what is there,
and the last line printed is one SHA-256 of all of it: names, modes, owners, flags, contents.
The files are Apple's: they stay on the machine that fetched them."""
import argparse, collections, concurrent.futures, hashlib, importlib.util, json, multiprocessing, os, re, shutil, struct, sys, time, zipfile

here = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location("library_cache", os.path.join(here, "..", "ci", "library-cache.py"))
cache = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(cache)
sys.path.insert(0, here)
import signed_list

FIXED = {"1": 1, "2": 2, "4": 4, "8": 8, "F": 4, "G": 20, "H": 32, "I": 48, "J": 64, "S": 8, "T": 12, "*": 0}
OTHERS = re.compile(r"System/Library/dyld/(aot_shared_cache|dyld_shared_cache_(arm64e|x86_64(\.|$)))")
SMALL = re.compile(r"(bin|sbin|usr/(bin|sbin|lib|libexec|share/(zoneinfo|zoneinfo\.default|misc|terminfo|locale|icu|file|vim|firmlinks))|System/Library/(dyld|OpenSSL|Perl|Security|Sandbox|Templates/Data"
                   r"|xpc|LaunchDaemons|OpenDirectory|DirectoryServices|KernelCollections/BootKernelExtensions\.kc|Extensions/System\.kext|Filesystems"
                   r"|CoreServices/(SystemVersion|systemversion)\.\w+))(/|$)")
PIECE = signed_list.PIECE
DYLD = "System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld"


def header(h):
    """An entry's values by key, and its contents in their order: (key, size)."""
    at, out, blobs = 0, {}, []
    while at < len(h):
        key, kind, at = h[at:at + 3].decode("latin-1"), chr(h[at + 3]), at + 4
        if kind in FIXED:
            n = FIXED[kind]
            out[key] = int.from_bytes(h[at:at + n], "little") if kind in "1248" else h[at:at + n]
        elif kind == "P":
            n = 2 + struct.unpack_from("<H", h, at)[0]
            out[key] = h[at + 2:at + n].decode("utf-8", "surrogateescape")
        elif kind in "ABC":
            n = 2 << "ABC".index(kind)
            blobs.append((key, int.from_bytes(h[at:at + n], "little")))
        else:
            raise ValueError("field %s of type %r" % (key, kind))
        at += n
    return out, blobs


def first_name(z, remote, name):
    """The first file or link of a payload, without reading more than its start."""
    b = b"".join(cache.contents(z, remote, name, most=64 << 10))
    b = cache.lzma.LZMADecompressor().decompress(b[28:], 4096) if b[28:34] == b"\xfd7zXZ\0" else b[28:28 + 4096]
    return header(b[6:struct.unpack_from("<H", b, 4)[0]])[0].get("PAT", "")


def safe(root, path):
    if path.startswith("/") or ".." in path.split("/") or "\0" in path:
        raise ValueError("a path that leads elsewhere: %r" % path)
    return os.path.join(root, path) if path else root


def dated(path, when):
    seconds, nano = struct.unpack("<QI", when) if len(when) == 12 else (0, 0)
    os.utime(path, ns=(seconds * 10**9 + nano,) * 2, follow_symlinks=False)


def in_pieces(b, last):
    if not last and len(b) % PIECE:
        raise ValueError("a piece of %d bytes in the middle of a file" % len(b))
    return b"".join(hashlib.sha256(b[i:i + PIECE] if len(b) - i >= PIECE else b[i:].ljust(-(-(len(b) - i) // 4096) * 4096, b"\0")).digest() for i in range(0, len(b), PIECE))


def unpack(job):
    """One payload: [(path, kind, mode, uid, gid, flags, size, sha256 or target)]."""
    url, name, root, small, keeps, signed = job
    remote = cache.Remote(url)
    z = zipfile.ZipFile(remote)
    took, pieces = [], {}
    with concurrent.futures.ThreadPoolExecutor(1) as one:
        blocks = cache.contents(z, remote, name)
        r = cache.Reader(cache.pbzx(cache.Reader(blocks), one))
        while True:
            head = r.read(6)
            if not head:
                break
            if head[:4] not in (b"YAA1", b"AA01"):
                raise ValueError("%r in place of an entry in %s" % (head, name))
            h, blobs = header(r.read(struct.unpack("<H", head[4:])[0] - 6))
            path, kind = h.get("PAT", ""), chr(h["TYP"])
            wanted = not OTHERS.match(path) and (not small or SMALL.match(path)) and not path.startswith("System/Volumes/Preboot/Cryptexes")
            to, fact = safe(root, path), ""
            if wanted and keeps and kind in "FL":
                os.makedirs(os.path.dirname(to), exist_ok=True)
            out, size = None, 0
            for key, left in blobs:
                keep = wanted and kind == "F" and key == "DAT"
                if keep:
                    out, hashed, size = open(to if keeps else os.devnull, "xb" if keeps else "wb"), hashlib.sha256(), left
                while left:
                    b = r.read(min(left, 4 << 20))
                    if not b:
                        raise ValueError("%s ends in a file" % name)
                    if keep:
                        out.write(b)
                        hashed.update(b)
                        if signed:
                            pieces.setdefault(path, []).append(in_pieces(b, len(b) == left))
                    left -= len(b)
                if keep:
                    out.close()
                    fact = hashed.hexdigest()
            if not wanted:
                continue
            if kind == "F":
                if out is None:
                    open(to if keeps else os.devnull, "xb" if keeps else "wb").close()
                    fact = hashlib.sha256().hexdigest()
                if keeps:
                    os.chmod(to, 0o755 if h["MOD"] & 0o111 else 0o644)
                    dated(to, h.get("MTM", b""))
            elif kind == "L":
                fact = h["LNK"]
                if keeps:
                    os.symlink(fact, to)
                    dated(to, h.get("MTM", b""))
            elif kind == "D":
                if keeps:
                    os.makedirs(to, exist_ok=True)
                fact = h.get("MTM", b"").hex()
            else:
                raise ValueError("%s is of kind %s" % (path, kind))
            took.append((path, kind, h.get("MOD", 0), h.get("UID", 0), h.get("GID", 0), h.get("FLG", 0), size, fact))
    return name, took, remote.got, {p: b"".join(h) for p, h in pieces.items()}


def digest(files, libraries):
    """One hash of everything, the same for every run: WholeMacOS.swift makes it too."""
    h = hashlib.sha256()
    for path, (kind, mode, uid, gid, flags, size, fact) in sorted(files.items(), key=lambda x: os.fsencode(x[0])):
        h.update(os.fsencode("%o\t%d\t%d\t%x\t%s\t%d\t%s\t%s\n" % (mode & 0o7777, uid, gid, flags, kind, size, "" if kind == "D" else fact, path)))
    for name, (size, fact) in sorted(libraries.items()):
        h.update(("%d\t%s\t%s\n" % (size, fact, name)).encode())
    return h.hexdigest()


def address(source):
    if source.startswith("https://") or os.path.exists(source):
        return source
    with open(os.path.join(here, "..", "recoveries.json")) as f:
        for e in json.load(f)["recoveries"]:
            if source in (e["version"], e["build"]) and e.get("update"):
                return e["update"]
    sys.exit("no address known for %s: give the update's" % source)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("source"), p.add_argument("dir"), p.add_argument("--small", action="store_true"), p.add_argument("--sum", action="store_true"), p.add_argument("--signed", action="store_true")
    a = p.parse_args()
    root = os.path.abspath(a.dir)
    if os.path.exists(root) and os.listdir(root):
        sys.exit("%s isn't empty" % root)
    os.makedirs(root, exist_ok=True)
    os.umask(0o022)
    url, start = address(a.source), time.time()
    remote = cache.Remote(url)
    z = zipfile.ZipFile(remote)
    names = [n for n in z.namelist() if re.search(r"payloadv2/payload\.\d+$", n)]
    with concurrent.futures.ThreadPoolExecutor(16) as many:
        begins = list(many.map(lambda n: first_name(z, remote, n), names))
    # From 12 on each library cache has a payload of its own.
    names = [n for n, first in zip(names, begins) if not OTHERS.match(first)]
    names.sort(key=lambda n: -z.getinfo(n).file_size)
    images = [n for n in z.namelist() if n.endswith("image_patches/cryptex-system-x86_64")]
    files, got, pieces = {}, remote.got, {}
    # Processes for the payloads, as unpacking keeps Python busy; the image with the library cache goes beside them.
    with concurrent.futures.ProcessPoolExecutor(os.cpu_count(), multiprocessing.get_context("spawn")) as pool:
        jobs = [pool.submit(unpack, (url, n, root, a.small, not a.sum, a.signed)) for n in names]
        if images:
            folder = os.path.join(root, DYLD)
            os.makedirs(folder)
            image = cache.Remote(url)
            with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as threads:
                cache.from_image(zipfile.ZipFile(image), image, images[0], "x86_64h", folder, threads)
            got += image.got
        for done in concurrent.futures.as_completed(jobs):
            name, took, read, of_files = done.result()
            pieces.update(of_files)
            got += read
            for path, *facts in took:
                if path in files:
                    if {facts[0], files[path][0]} != {"D"}:
                        raise ValueError("%s twice" % path)
                    facts = min(facts, files[path])
                files[path] = facts
    for path in [] if a.sum else sorted((p for p, f in files.items() if f[0] == "D"), key=lambda p: -p.count("/")):
        dated(safe(root, path), bytes.fromhex(files[path][6]))
    with open(root + ".facts", "w", encoding="utf-8", errors="surrogateescape") as f:
        for path, (_, mode, uid, gid, flags, _, _) in sorted(files.items()):
            f.write("%o\t%d\t%d\t%x\t%s\n" % (mode & 0o7777, uid, gid, flags, path))
    libraries = {}
    if images:
        for name in os.listdir(folder):
            with open(os.path.join(folder, name), "rb") as f:
                libraries[name] = os.stat(f.fileno()).st_size, hashlib.file_digest(f, "sha256").hexdigest()
    if a.signed:
        text = signed_list.entries(sys.modules[__name__], signed_list.signed_list(cache, z, remote)[1])
        known = signed_list.hashes(text["digest.db"])
        bad = [p for p, h in pieces.items() if any(h[i:i + 32] not in known for i in range(0, len(h), 32))]
        said = cache.vouched(z, {n: {"cdhash": cache.checked(os.path.join(folder, n))[1]} for n in libraries}, True) if libraries else "none beside the files"
        print("signed: %d of %d files that hold anything, by %d hashes; the library cache: %s" % (len(pieces) - len(bad), len(pieces), len(known), said))
        packed = [p for p in bad if files[p][4] & 0x20]
        print("the other %d: %d that macOS keeps packed beside their names (up to %d bytes), %d more" % (len(bad), len(packed), max([files[p][5] for p in packed], default=0), len(bad) - len(packed)))
        for p in sorted(set(bad) - set(packed))[:12]:
            print("not signed: %s %r" % (p, files[p][:6]))
    if a.sum:
        shutil.rmtree(root)
    kinds = collections.Counter(f[0] for f in files.values())
    print("%d files, %d folders, %d links, %.2f GB, from %.2f GB of an update of %.2f GB, in %.0f s" % (
        kinds["F"], kinds["D"], kinds["L"], sum(f[5] for f in files.values()) / 1e9, got / 1e9, remote.size / 1e9, time.time() - start), flush=True)
    with open(root + ".json", "w") as f:
        json.dump({"update": url, "small": a.small, "files": files, "libraries": libraries}, f)
    print("sha256 %s" % digest(files, libraries), flush=True)


if __name__ == "__main__":
    main()
