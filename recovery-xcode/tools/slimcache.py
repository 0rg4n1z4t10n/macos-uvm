#!/usr/bin/env python3
"""Leave out of a dyld shared cache the libraries that nobody loads: their pages become holes, all offsets stay.

slimcache.py CACHE KEEP... -o OUT [--copy] [--root DIR]... [--soft]
    CACHE   dyld_shared_cache_x86_64h; its parts (.01, .02 ...) are found beside it
    KEEP    files with one library a line (a path, or only its last part), or a cache's .map file. Whatever these
            libraries link to is kept too, weak links included: dyld loads those as well when the cache has them
    --copy  OUT/dyld: the parts as sparse files, for hostfs's `cache OUT/dyld /System/Library/dyld` or as they are
    --root  a system the cache is for: Apple's prepared start of a program stays only if that program is found there
            and links to nothing that was cut. Without it every program is started the general way
    --soft  also keep libraries that a kept one only names in its strings, as it may open them later
    Writes OUT/ranges.tsv (part, offset, length of what stays), OUT/libraries.tsv, OUT/cut-libraries.txt,
    OUT/named.tsv (cut libraries whose path is in a kept one's strings) and prints the sizes.

slimcache.py whose OUT/cut-libraries.txt LOG...
    the cut libraries that dyld messages or crash reports (.ips) are about; exits 1 if there are any

A program that wants a cut library gets dyld's "no such file, not in dyld cache", because the library's names are
taken out of the cache's index. See layers.md.
"""
import argparse, bisect, collections, glob, hashlib, json, mmap, os, re, shutil, struct, sys

PAGE = 4096
SEGMENT, SYMTAB, DYSYMTAB, INFO = 0x19, 0x2, 0xB, {0x22, 0x80000022}
LINKEDIT_DATA = {0x1D, 0x1E, 0x26, 0x29, 0x2B, 0x2E, 0x36, 0x80000033, 0x80000034}
LINKS = {0xC, 0x20, 0x80000018, 0x8000001F, 0x80000023}
ID_DYLIB, WEAK = 0xD, 0x80000018


def merge(ranges):
    out = []
    for a, b in sorted(r for r in ranges if r[1] > r[0]):
        if out and a <= out[-1][1]:
            out[-1][1] = max(out[-1][1], b)
        else:
            out.append([a, b])
    return out


def subtract(ranges, take):
    out, i = [], 0
    for a, b in ranges:
        while i < len(take) and take[i][1] <= a:
            i += 1
        j = i
        while a < b:
            if j == len(take) or take[j][0] >= b:
                out.append([a, b])
                break
            if take[j][0] > a:
                out.append([a, take[j][0]])
            a = max(a, take[j][1])
            j += 1
    return out


def length(ranges):
    return sum(b - a for a, b in ranges)


def uleb(data, at):
    value = shift = 0
    while True:
        byte = data[at]
        value |= (byte & 127) << shift
        at, shift = at + 1, shift + 7
        if byte < 128:
            return value, at


class Part:
    def __init__(self, path):
        self.path, self.name, self.file = path, os.path.basename(path), open(path, "rb")
        self.size = os.path.getsize(path)
        self.data = mmap.mmap(self.file.fileno(), 0, access=mmap.ACCESS_READ)
        if self.data[:7] != b"dyld_v1":
            sys.exit("%s: not a dyld cache" % path)
        at, count = struct.unpack_from("<2I", self.data, 0x10)
        self.maps = [struct.unpack_from("<3Q", self.data, at + 32 * i) for i in range(count)]
        self.slides = []
        if at > 0x138:
            at, count = struct.unpack_from("<2I", self.data, 0x138)
            for i in range(count):
                start, size, off, info, info_size = struct.unpack_from("<5Q", self.data, at + 56 * i)
                if info_size:
                    self.slides.append((start, size, off, info))
        self.cut, self.kept, self.back, self.patches, self.tables = [], [], set(), {}, {}


class Cache:
    def __init__(self, path):
        parts = sorted(p for p in glob.glob(glob.escape(path) + ".*") if re.search(r"\.(\d+|symbols)$", p))
        self.parts = [Part(p) for p in [path] + parts]
        main = self.parts[0].data
        self.main, header = main, struct.unpack_from("<I", main, 0x10)[0]
        if header < 0x1D0:
            sys.exit("%s: a cache of macOS 12 or older, which this doesn't read" % path)
        at, count = struct.unpack_from("<2I", main, 0x188)
        for i in range(count):
            uuid = main[at + 56 * i:at + 56 * i + 16]
            if uuid not in [p.data[0x58:0x68] for p in self.parts[1:]]:
                sys.exit("%s: part %d of %d is missing or from another cache" % (path, i + 1, count))
        self.spans = sorted((start, start + size, off - start, p) for p in self.parts for start, size, off in p.maps)
        self.starts = [s[0] for s in self.spans]
        at, count = struct.unpack_from("<2I", main, 0x1C0)
        self.images = [struct.unpack_from("<Q", main, at + 32 * i)[0] for i in range(count)]
        self.names = [self.string(self.parts[0], struct.unpack_from("<I", main, at + 32 * i + 24)[0]) for i in range(count)]
        self.index = {n: i for i, n in enumerate(self.names)}
        self.trie = self.table(0x108, "<2Q")
        self.programs = self.table(0x160, "<QI")

    @staticmethod
    def string(part, at):
        return part.data[at:part.data.find(b"\0", at)].decode()

    def table(self, field, form):
        address, size = struct.unpack_from(form, self.main, field)
        if not address or not size:
            return None
        part, at = self.where(address)
        return part, at, size

    def where(self, address):
        i = bisect.bisect_right(self.starts, address) - 1
        if i < 0 or address >= self.spans[i][1]:
            raise ValueError("%#x is in no part of the cache" % address)
        return self.spans[i][3], address + self.spans[i][2]

    def find(self, name):
        if name in self.index:
            return self.index[name]
        return walk(self.table_bytes(self.trie), name) if self.trie else None

    def table_bytes(self, table):
        part, at, size = table
        if at not in part.tables:
            part.tables[at] = part.data[at:at + size]
        return part.tables[at]


def walk(trie, name):
    """The value of NAME, looked up the way dyld does."""
    want, node = name.encode() + b"\0", 0
    while True:
        size, at = uleb(trie, node)
        if want == b"\0":
            return uleb(trie, at)[0] if size else None
        at += size
        children, at, node = trie[at], at + 1, None
        for _ in range(children):
            end = trie.index(b"\0", at)
            edge = trie[at:end]
            target, at = uleb(trie, end + 1)
            if want.startswith(edge):
                want, node = want[len(edge):], target
                break
        if node is None:
            return None


def entries(trie):
    """Every (name, node, value) of a trie."""
    todo = [(b"", 0)]
    while todo:
        name, node = todo.pop()
        size, at = uleb(trie, node)
        if size:
            yield name.decode(), node, uleb(trie, at)[0]
        at += size
        children, at = trie[at], at + 1
        for _ in range(children):
            end = trie.index(b"\0", at)
            target, after = uleb(trie, end + 1)
            todo.append((name + trie[at:end], target))
            at = after


def forget(trie, nodes):
    """The trie, same length, without what these nodes stand for; longer names that go through them stay."""
    trie = bytearray(trie)
    for node in nodes:
        size, at = uleb(trie, node)
        at += size
        end = at + 1
        for _ in range(trie[at]):
            end = uleb(trie, trie.index(b"\0", end) + 1)[1]
        rest = b"\0" + trie[at:end]
        trie[node:end] = rest + bytes(end - node - len(rest))
    return bytes(trie)


class Library:
    """What belongs to one library: ranges of addresses, its links, and where its strings are."""

    def __init__(self, cache, address):
        self.cache, self.links, self.segments, self.ranges, self.strings = cache, [], [], [], None
        self.cstrings, linkedit, tables = [], None, []
        part, base = cache.where(address)
        data = part.data
        magic, _, _, _, count, size = struct.unpack_from("<6I", data, base)
        if magic != 0xFEEDFACF:
            sys.exit("no library at %#x: was this cache cut before?" % address)
        at = base + 32
        for _ in range(count):
            cmd, n = struct.unpack_from("<2I", data, at)
            if cmd == SEGMENT:
                name = data[at + 8:at + 24].rstrip(b"\0")
                start, span, off = struct.unpack_from("<3Q", data, at + 24)
                if name == b"__LINKEDIT":
                    linkedit = start - off
                elif span:
                    self.segments.append((start, start + span))
                    for s in range(at + 72, at + n, 80):
                        if data[s:s + 16].rstrip(b"\0") == b"__cstring":
                            self.cstrings.append(struct.unpack_from("<2Q", data, s + 32))
            elif cmd in LINKS:
                s = at + struct.unpack_from("<I", data, at + 8)[0]
                self.links.append(data[s:at + n].split(b"\0")[0].decode())
            elif cmd == SYMTAB:
                symbols, nsyms, pool, pool_size = struct.unpack_from("<4I", data, at + 8)
                tables.append((symbols, 16 * nsyms))
                self.strings = (symbols, nsyms, pool, pool_size)
            elif cmd == DYSYMTAB:
                off, num = struct.unpack_from("<2I", data, at + 56)
                tables.append((off, 4 * num))
            elif cmd in INFO:
                tables += [struct.unpack_from("<2I", data, at + 8 + 8 * k) for k in range(5)]
            elif cmd in LINKEDIT_DATA:
                tables.append(struct.unpack_from("<2I", data, at + 8))
            at += n
        self.linkedit = linkedit
        self.tables = [(linkedit + a, linkedit + a + n) for a, n in tables if n] if linkedit is not None else []
        self.ranges = self.segments + self.tables

    def pool(self):
        _, _, pool, size = self.strings
        return self.linkedit + pool, self.linkedit + pool + size

    def used_strings(self):
        """The pages of the string pool that this library's symbols use."""
        symbols, count, pool, _ = self.strings
        part, at = self.cache.where(self.linkedit + symbols)
        _, base = self.cache.where(self.linkedit + pool)
        data, pages = part.data, set()
        for (n,) in struct.iter_unpack("<I12x", data[at:at + 16 * count]):
            pages.update(range((base + n) // PAGE, data.find(b"\0", base + n) // PAGE + 1))
        return part, [(p * PAGE, p * PAGE + PAGE) for p in pages]


def wanted(files):
    names = []
    for path in files:
        for line in open(path, errors="replace"):
            line = line.rstrip("\n")
            if path.endswith(".map") and not line.startswith("/"):
                continue
            line = line.split("\t")[0].split("#")[0].strip()
            if line:
                names.append(line)
    return names


def closure(cache, libraries, names, soft):
    by_last = collections.defaultdict(list)
    for i, n in enumerate(cache.names):
        by_last[n.rsplit("/", 1)[1]].append(i)
    keep, unknown, lost, todo = {}, [], set(), []
    for n in names:
        hits = [cache.find(n)] if "/" in n else by_last.get(n, [])
        hits = [h for h in hits if h is not None]
        if not hits:
            unknown.append(n)
        todo += [(h, "asked for") for h in hits]
    while todo:
        i, why = todo.pop()
        if i in keep:
            continue
        keep[i] = why
        for link in libraries[i].links:
            hit = cache.find(link)
            if hit is None:
                lost.add(link)
            else:
                todo.append((hit, "linked by " + cache.names[i]))
        if soft:
            todo += [(k, "named by " + cache.names[i]) for k in named(cache, libraries[i])]
    return keep, unknown, lost


def named(cache, library):
    found = set()
    for address, size in library.cstrings:
        part, at = cache.where(address)
        for path in re.findall(rb"(?<![^\0])/(?:System|usr)/[^\0\n]{4,300}(?=\0)", part.data[at:at + size]):
            hit = cache.find(path.decode(errors="replace"))
            if hit is not None:
                found.add(hit)
    return found


def spread(cache, ranges, what):
    """Address ranges as ranges of the parts' files."""
    for a, b in ranges:
        while a < b:
            i = bisect.bisect_right(cache.starts, a) - 1
            start, end, shift, part = cache.spans[i]
            if i < 0 or a >= end:
                raise ValueError("%#x is in no part of the cache" % a)
            to = min(b, end)
            getattr(part, what).append((a + shift, to + shift))
            a = to


def holes(part):
    """Pages with nothing but what was cut, and zeros."""
    part.own = merge(part.kept)
    part.gone = cut = subtract(merge(part.cut), part.own)
    out, edges = [], collections.defaultdict(list)
    for a, b in cut:
        first, last = -(-a // PAGE), b // PAGE
        if first < last:
            out.append((first * PAGE, last * PAGE))
        for p in {a // PAGE, (b - 1) // PAGE}:
            if not first <= p < last:
                edges[p].append((max(a, p * PAGE), min(b, p * PAGE + PAGE)))
    for p, ranges in edges.items():
        end = min(p * PAGE + PAGE, part.size)
        if not any(part.data[a:b].count(0) != b - a for a, b in subtract([[p * PAGE, end]], merge(ranges))):
            out.append((p * PAGE, end))
    return merge(out)


def inside(ranges, at):
    i = bisect.bisect_right(ranges, [at, 1 << 64]) - 1
    return i >= 0 and at < ranges[i][1]


def follow_pointers(cache):
    """Bring back cut pages that a pointer in kept data leads to: shared strings and the like. Says who needed them."""
    base, top = cache.starts[0], max(s[1] for s in cache.spans)
    gone, needed = bytearray((top - base) // PAGE + 1), {}
    for start, end, shift, part in cache.spans:
        for a, b in part.holes:
            a, b = max(a - shift, start), min(b - shift, end)
            if a < b:
                first, last = (a - base) // PAGE, (b - base + PAGE - 1) // PAGE
                gone[first:last] = b"\1" * (last - first)
    todo, slides, skipped, shared = [], [], 0, 0
    for part in cache.parts:
        for start, size, off, info in part.slides:
            if struct.unpack_from("<I", part.data, info)[0] != 2:
                skipped += 1
                continue
            _, page, starts_at, count, extras_at, extras, mask, add = struct.unpack_from("<6I2Q", part.data, info)
            starts = struct.unpack_from("<%dH" % count, part.data, info + starts_at)
            more = struct.unpack_from("<%dH" % extras, part.data, info + extras_at)
            shift = (mask & -mask).bit_length() - 1 - 2
            slides.append((start, start + size, off, part, page, starts, more, mask, add, shift))
            todo += [(len(slides) - 1, i) for i in range(count) if not gone[(start + i * page - base) // PAGE]]
    while todo:
        n, i = todo.pop()
        start, _, off, part, page, starts, more, mask, add, shift = slides[n]
        first = starts[i]
        if first == 0x4000:
            continue
        chains = [first & 0x3FFF]
        if first & 0x8000:
            chains, k = [], first & 0x3FFF
            while True:
                chains.append(more[k] & 0x3FFF)
                if more[k] & 0x8000:
                    break
                k += 1
        words = struct.unpack_from("<%dI" % (page // 4), part.data, off + i * page)
        low, high = mask & 0xFFFFFFFF ^ 0xFFFFFFFF, mask >> 32
        for at in chains:
            while True:
                w = words[at + 1] if at + 1 < page // 4 else 0
                delta = (w & high) << 32 >> shift
                value = words[at] & low | (w & ~high) << 32
                target = value + add - base if value else -1
                if 0 <= target < top - base and gone[target // PAGE]:
                    here = off + i * page + 4 * at
                    if here // PAGE in part.back or inside(part.own, here):
                        gone[target // PAGE] = 0
                        needed[target // PAGE * PAGE + base] = start + i * page + 4 * at
                        to, where = cache.where(target + base)
                        to.back.add(where // PAGE)
                        todo += [(m, (target + base - s[0]) // page) for m, s in enumerate(slides) if s[0] <= target + base < s[1]]
                    elif not inside(part.gone, here):
                        shared += 1
                if not delta:
                    break
                at += delta // 4
    for part in cache.parts:
        part.kept += [(p * PAGE, p * PAGE + PAGE) for p in part.back]
    return needed, skipped, shared


def program_links(path):
    try:
        with open(path, "rb") as f:
            data = f.read(4096)
            many = struct.unpack_from(">2I", data)
            base = 0
            if many[0] == 0xCAFEBABE and many[1] < 32:
                base = next((o for c, _, o, _, _ in struct.iter_unpack(">5I", data[8:8 + 20 * many[1]]) if c == 0x01000007), None)
                if base is None:
                    return None
            f.seek(base)
            head = f.read(32)
            magic, _, _, _, count, size = struct.unpack_from("<6I", head)
            if magic != 0xFEEDFACF:
                return None
            data = f.read(size)
    except (OSError, struct.error):
        return None
    links, at = [], 0
    for _ in range(count):
        cmd, n = struct.unpack_from("<2I", data, at)
        if cmd in LINKS:
            links.append((data[at + struct.unpack_from("<I", data, at + 8)[0]:at + n].split(b"\0")[0].decode(), cmd))
        at += n
    return links


def cut_programs(cache, keep, roots):
    trie, gone, total = cache.table_bytes(cache.programs), [], 0
    for name, node, _ in entries(trie):
        total += 1
        links = next((k for k in (program_links(r + name) for r in roots) if k is not None), None)
        found = [(cache.find(n), cmd) for n, cmd in links or []]
        if links is None or any(i not in keep and not (i is None and cmd == WEAK) for i, cmd in found):
            gone.append(node)
    return forget(trie, gone), total - len(gone), total


def patch(table, new):
    part, at, size = table
    old = part.data[at:at + size]
    for page in range(at // PAGE, (at + size - 1) // PAGE + 1):
        a, b = max(at, page * PAGE), min(at + size, page * PAGE + PAGE)
        if old[a - at:b - at] != new[a - at:b - at]:
            data = part.patches.setdefault(page, bytearray(part.data[page * PAGE:page * PAGE + PAGE]))
            data[a - page * PAGE:b - page * PAGE] = new[a - at:b - at]


def sign(part):
    """The hashes of the changed pages, in the cache's own signature. hostfs reads that one to make its own."""
    at, size = struct.unpack_from("<2Q", part.data, 0x28)
    if not part.patches or not size:
        return
    magic, _, count = struct.unpack_from(">3I", part.data, at)
    if magic != 0xFADE0CC0:
        sys.exit("%s: no signature where the header says" % part.path)
    changes = []
    for i in range(count):
        where = at + struct.unpack_from(">I", part.data, at + 16 + 8 * i)[0]
        f = struct.unpack_from(">9I4B", part.data, where)
        if f[0] != 0xFADE0C02:
            continue
        kind = {1: hashlib.sha1, 2: hashlib.sha256, 3: hashlib.sha256}.get(f[10])
        if kind is None or 1 << f[12] != PAGE:
            sys.exit("%s: a signature with hashes of kind %d for pages of %d bytes" % (part.path, f[10], 1 << f[12]))
        for page, data in part.patches.items():
            if page < f[7]:
                changes.append((where + f[4] + page * f[9], kind(data).digest()[:f[9]]))
    for where, digest in changes:
        for k, byte in enumerate(digest):
            page = (where + k) // PAGE
            data = part.patches.setdefault(page, bytearray(part.data[page * PAGE:page * PAGE + PAGE]))
            data[(where + k) % PAGE] = byte


def copy(part, folder):
    path = os.path.join(folder, part.name)
    with open(path, "wb") as f:
        f.truncate(part.size)
        for a, b in part.stay:
            for at in range(a, b, 1 << 24):
                f.seek(at)
                f.write(part.data[at:min(b, at + (1 << 24))])
        for page, data in part.patches.items():
            f.seek(page * PAGE)
            f.write(data)


def slim(options):
    cache = Cache(options.cache)
    libraries = [Library(cache, a) for a in cache.images]
    keep, unknown, lost = closure(cache, libraries, wanted(options.keep), options.soft)
    asked = sum(why == "asked for" for why in keep.values())
    if not keep:
        sys.exit("none of the libraries to keep is in this cache")
    if not cache.trie:
        sys.exit("this cache has no index of its libraries' names, so cut ones would load as zeros")
    for i, lib in enumerate(libraries):
        spread(cache, lib.ranges, "kept" if i in keep else "cut")
    pools = set()
    for i, lib in enumerate(libraries):
        if lib.strings and lib.strings[3]:
            pools.add(lib.pool())
            if i in keep and lib.strings[1]:
                part, pages = lib.used_strings()
                part.kept += pages
    spread(cache, pools, "cut")
    for part in cache.parts:
        part.holes = holes(part)
    before = sum(length(p.holes) for p in cache.parts)
    needed, skipped, shared = follow_pointers(cache)

    trie = cache.table_bytes(cache.trie)
    shorter = forget(trie, [node for _, node, i in entries(trie) if i not in keep])
    for i, name in enumerate(cache.names):
        if walk(shorter, name) != (i if i in keep else None):
            sys.exit("%s: the changed index says %s" % (name, walk(shorter, name)))
    patch(cache.trie, shorter)
    programs = (0, 0)
    if cache.programs:
        new, *programs = cut_programs(cache, keep, options.root)
        patch(cache.programs, new)

    out = options.output
    os.makedirs(out + "/dyld" if options.copy else out, exist_ok=True)
    stays = 0
    print("%-34s %9s %9s" % ("part", "MB", "MB kept"))
    with open(out + "/ranges.tsv", "w") as f:
        for part in cache.parts:
            part.holes = holes(part)
            part.stay = subtract([[0, part.size]], part.holes)
            sign(part)
            stays += length(part.stay)
            print("%-34s %9.1f %9.1f" % (part.name, part.size / 1e6, length(part.stay) / 1e6))
            f.writelines("%s\t%d\t%d\n" % (part.name, a, b - a) for a, b in part.stay)
    total = sum(p.size for p in cache.parts)
    print("%-34s %9.1f %9.1f  (%.0f%%)" % ("all", total / 1e6, stays / 1e6, 100 * stays / total))
    if options.copy:
        for part in cache.parts:
            copy(part, out + "/dyld")
        for extra in (".map", ".atlas"):
            if os.path.exists(options.cache + extra):
                shutil.copyfile(options.cache + extra, out + "/dyld/" + os.path.basename(options.cache) + extra)

    sizes, soft = [length(merge(lib.ranges)) for lib in libraries], collections.defaultdict(list)
    for i in keep:
        for k in named(cache, libraries[i]):
            if k not in keep:
                soft[k].append(cache.names[i])
    with open(out + "/libraries.tsv", "w") as f:
        for i in sorted(range(len(sizes)), key=lambda i: -sizes[i]):
            f.write("%s\t%s\t%d\t%s\n" % ("kept" if i in keep else "cut", cache.names[i], sizes[i], keep.get(i, "")))
    with open(out + "/named.tsv", "w") as f:
        f.writelines("%s\t%s\n" % (cache.names[k], " ".join(sorted(v))) for k, v in sorted(soft.items(), key=lambda s: cache.names[s[0]]))
    with open(out + "/cut-libraries.txt", "w") as f:
        f.write("# base %#x\n" % cache.starts[0])
        for i, lib in enumerate(libraries):
            if i not in keep:
                f.write("%s\t%s\n" % (cache.names[i], " ".join("%x-%x" % s for s in lib.segments)))
    if options.copy:
        shutil.copyfile(out + "/cut-libraries.txt", out + "/dyld/cut-libraries.txt")

    own = sum(sizes[i] for i in keep)
    print("libraries: %d of %d kept (%d asked for, %d through links), %.1f MB of their own; %.1f MB more are shared tables and other libraries' halves of shared pages"
          % (len(keep), len(libraries), asked, len(keep) - asked, own / 1e6, (stays - own) / 1e6))
    print("pages of cut libraries that kept data points to: %.1f MB of %.1f, kept as well" % (len(needed) * PAGE / 1e6, before / 1e6))
    owners = sorted((a, b, i) for i, lib in enumerate(libraries) for a, b in lib.segments)

    def owner(address):
        k = bisect.bisect_right(owners, (address, 1 << 64, 0)) - 1
        return cache.names[owners[k][2]] if k >= 0 and address < owners[k][1] else "a shared table"
    pairs = collections.Counter((owner(address), owner(by)) for address, by in needed.items())
    for (to, by), n in pairs.most_common(10):
        print("  %5d pages of %s for %s" % (n, to, by))
    print("pointers from shared tables to cut pages, which stay holes: %d" % shared)
    if skipped:
        print("NOT CHECKED: pointers in %d ranges, whose slide info isn't of version 2" % skipped)
    print("programs with a start prepared by Apple: %d of %d kept" % tuple(programs))
    print("cut libraries that a kept one names in its strings: %d (named.tsv)" % len(soft))
    if lost:
        print("links to libraries that aren't in this cache: %d" % len(lost))
    if unknown:
        print("asked for, but not in this cache: %d, such as %s" % (len(unknown), " ".join(unknown[:5])))


def whose(table, logs):
    segments, names, base = [], set(), 0
    for line in open(table):
        if line.startswith("# base"):
            base = int(line.split()[2], 16)
            continue
        name, _, ranges = line.rstrip("\n").partition("\t")
        names.add(name)
        segments += [(int(a, 16), int(b, 16), name) for a, b in (r.split("-") for r in ranges.split())]
    short = {re.sub(r"/Versions/[^/]+", "", n): n for n in names}
    segments.sort()
    found = collections.Counter()
    for log in logs:
        text = open(log, errors="replace").read()
        for path in set(re.findall(r"/(?:System|usr)/[^\s'\",:()]+", text)):
            hit = path if path in names else short.get(path)
            if hit:
                found[hit, log, "named"] += 1
        try:
            report = json.loads(text[text.index("\n"):])
            start, images = report["sharedCache"]["base"], report["usedImages"]
        except (ValueError, KeyError, TypeError):
            continue
        for thread in report.get("threads", []):
            for frame in thread.get("frames", []):
                address = images[frame["imageIndex"]].get("base", 0) + frame["imageOffset"] - start + base
                k = bisect.bisect_right(segments, (address, 1 << 64, "")) - 1
                if k >= 0 and address < segments[k][1]:
                    found[segments[k][2], log, "ran"] += 1
    for (name, log, how), n in sorted(found.items()):
        print("%s: cut library %s: %s" % (log, "code was run" if how == "ran" else "is named", name))
    return 1 if found else 0


def main():
    if sys.argv[1:2] == ["whose"] and len(sys.argv) > 3:
        sys.exit(whose(sys.argv[2], sys.argv[3:]))
    p = argparse.ArgumentParser(usage=__doc__)
    p.add_argument("cache")
    p.add_argument("keep", nargs="+")
    p.add_argument("-o", "--output", required=True)
    p.add_argument("--copy", action="store_true")
    p.add_argument("--root", action="append", default=[])
    p.add_argument("--soft", action="store_true")
    slim(p.parse_args())


if __name__ == "__main__":
    main()
