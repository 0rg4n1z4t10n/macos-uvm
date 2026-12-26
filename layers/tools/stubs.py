#!/usr/bin/env python3
"""Empty stand-ins for Apple's libraries that the base lacks, so that a program which links them starts and can do everything else.

stubs.py --missing LIST | --have LIST  --zig ZIG  [--own FOLDER]  OUT FILE...

LIST: names of libraries (X.framework, libx.dylib) or their paths, one per line: those that the base lacks, or all that it has.
For each missing library that a FILE needs, writes OUT/X.framework/Versions/A/X or OUT/libx.dylib with just the symbols that the files take
from it. Functions return 0, classes answer every message with 0, constants are strings with their own name; what FOLDER/X.c defines for X is taken from there. No file or header of
Apple's is used. The loader finds them with DYLD_FALLBACK_FRAMEWORK_PATH=OUT and DYLD_FALLBACK_LIBRARY_PATH=OUT:/usr/lib,
which it ignores for programs with a hardened runtime that doesn't allow it.
"""
import argparse, collections, concurrent.futures, os, re, struct, subprocess, sys, tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import adhoc

CPU = {0x01000007: "x86_64", 0x0100000C: "aarch64"}
LOAD = {0xC, 0x80000018, 0x8000001F, 0x80000023, 0x20}
WEAK = 0x80000018
SOURCE = """#include <stddef.h>
typedef struct objc_object *id; typedef struct objc_class *Class; typedef struct objc_selector *SEL; typedef signed char BOOL;
extern BOOL class_addMethod(Class, SEL, id (*)(id, SEL), const char *); extern Class object_getClass(id);
extern int __CFConstantStringClassReference[];
struct text { void *isa; long flags; const char *s; long n; };
struct constant { const struct text *p; long rest[7]; };
__attribute__((unused)) static id nothing(id self, SEL cmd) { return NULL; }
__attribute__((objc_root_class)) @interface NSObject { Class isa; } @end
"""


def short(path):
    found = re.findall(r"([A-Za-z0-9_]+\.framework)/", path + "/")
    return found[-1] if found and not path.endswith(".dylib") else os.path.basename(path)


def slices(data):
    if len(data) < 32:
        return
    magic, n = struct.unpack_from(">II", data)
    if magic == 0xCAFEBABE and n < 20:
        for i in range(n):
            cpu, _, off, size, _ = struct.unpack_from(">IIIII", data, 8 + 20 * i)
            yield CPU.get(cpu), data[off:off + size]
    elif struct.unpack_from("<I", data)[0] == 0xFEEDFACF:
        yield CPU.get(struct.unpack_from("<I", data, 4)[0]), data


def imports(data):
    """[(library's path, weak, {symbol: is it called as a function})]"""
    libs, sections, sym, dy = [], [], None, None
    p = 32
    for _ in range(struct.unpack_from("<I", data, 16)[0]):
        cmd, n = struct.unpack_from("<II", data, p)
        if cmd in LOAD:
            s = struct.unpack_from("<I", data, p + 8)[0]
            libs.append((data[p + s:p + n].split(b"\0")[0].decode(), cmd == WEAK, {}))
        elif cmd == 0x19:
            for i in range(struct.unpack_from("<I", data, p + 64)[0]):
                q = p + 72 + 80 * i
                size = struct.unpack_from("<Q", data, q + 40)[0]
                flags, first, each = struct.unpack_from("<III", data, q + 64)
                if flags & 0xFF == 8 and each:
                    sections.append((first, size // each))
        elif cmd == 2:
            sym = struct.unpack_from("<IIII", data, p + 8)
        elif cmd == 0xB:
            dy = struct.unpack_from("<II", data, p + 8 + 12 * 4)
        p += n
    if not sym or not dy:
        return libs
    called = {struct.unpack_from("<I", data, dy[0] + 4 * i)[0] for first, count in sections for i in range(first, min(first + count, dy[1]))}
    for i in range(sym[1]):
        name, kind, _, desc, _ = struct.unpack_from("<IBBHQ", data, sym[0] + 16 * i)
        lib = desc >> 8
        if kind & 0xE0 == 0 and kind & 0xF == 1 and 0 < lib <= len(libs):
            start = sym[2] + name
            libs[lib - 1][2][data[start:data.index(b"\0", start)].decode()] = i in called
    return libs


def source(symbols):
    out, classes = [SOURCE], set()
    n = 0
    for s, function in sorted(symbols.items()):
        n += 1
        found = re.match(r"_OBJC_(?:META)?CLASS_\$_(\w+)$", s)
        if found:
            classes.add(found.group(1))
        elif function:
            out.append('long f%d(void) __asm__("%s"); long f%d(void) { return 0; }\n' % (n, s, n))
        else:
            name = s.lstrip("_")
            out.append('static const struct text t%d = { __CFConstantStringClassReference, 0x7c8, "%s", %d };\n'
                       'extern const struct constant c%d __asm__("%s"); const struct constant c%d __attribute__((aligned(16))) = { &t%d };\n' % (n, name, len(name), n, s, n, n))
    for c in sorted(classes):
        if c != "NSObject":
            out.append("@interface %s : NSObject @end\n@implementation %s\n"
                       '+ (BOOL)resolveClassMethod:(SEL)s { return class_addMethod(object_getClass((id)self), s, nothing, "@@:"); }\n'
                       '+ (BOOL)resolveInstanceMethod:(SEL)s { return class_addMethod((Class)self, s, nothing, "@@:"); }\n@end\n' % (c, c))
    return "".join(out)


def make(zig, out, arch, path, symbols, own):
    name = short(path)
    base = name[:-10] if name.endswith(".framework") else name
    mine = [os.path.join(own, base + ".c")] if own and os.path.isfile(os.path.join(own, base + ".c")) else []
    done_there = {"_" + f for p in mine for f in re.findall(r"^\w[\w *]*?[ *](\w+)\(.*\)\n\{", open(p).read(), re.M)}
    symbols = {s: f for s, f in symbols.items() if s not in done_there}
    folder = os.path.join(out, name, "Versions/A") if name.endswith(".framework") else out
    os.makedirs(folder, exist_ok=True)
    target = os.path.join(folder, base)
    with tempfile.TemporaryDirectory() as d:
        m = os.path.join(d, "stub.m")
        with open(m, "w") as f:
            f.write(source(symbols))
        done = subprocess.run([zig, "cc", "-target", arch + "-macos.13.0", "-shared", "-Os", "-Wl,-headerpad,0x100", "-w", "-Wl,-undefined,dynamic_lookup", "-install_name", path, "-o", os.path.join(d, "stub"), m, *mine],
                              capture_output=True, text=True)
        if done.returncode:
            return "%s: FAILED\n%s" % (name, done.stderr[-1500:])
        adhoc.sign(os.path.join(d, "stub"))
        os.replace(os.path.join(d, "stub"), target) if os.stat(d).st_dev == os.stat(folder).st_dev else subprocess.run(["cp", os.path.join(d, "stub"), target], check=True)
    kinds = collections.Counter("classes" if "CLASS_$_" in s else "functions" if f else "constants" for s, f in symbols.items())
    return "%s: %s%s" % (name, ", ".join("%d %s" % (n, k) for k, n in kinds.items()) or "no symbols", ", %d of our own" % len(done_there) if mine else "")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--missing"); ap.add_argument("--have"); ap.add_argument("--zig", default="zig"); ap.add_argument("--arch", default="x86_64"); ap.add_argument("--own")
    ap.add_argument("out"); ap.add_argument("files", nargs="+")
    a = ap.parse_args()
    with open(a.missing or a.have) as f:
        listed = {short(l.strip()) for l in f if l.strip() and l[0] != "#"}
    own, needs, paths = set(), collections.defaultdict(dict), {}
    todo = []
    for root in a.files:
        for d, _, fs in os.walk(root) if os.path.isdir(root) else [(os.path.dirname(root), 0, [os.path.basename(root)])]:
            todo += [os.path.join(d, f) for f in fs if not os.path.islink(os.path.join(d, f))]
    for p in todo:
        own.add(short(p)); own.add(os.path.basename(p))
        with open(p, "rb") as f:
            if f.read(4) not in (b"\xcf\xfa\xed\xfe", b"\xca\xfe\xba\xbe"):
                continue
            f.seek(0)
            for arch, part in slices(f.read()):
                for path, weak, symbols in imports(part) if arch == a.arch else ():
                    name = short(path)
                    if weak or not path.startswith(("/System/", "/usr/lib/")) or (name in listed) == bool(a.have):
                        continue
                    paths[name] = path
                    for s, function in symbols.items():
                        needs[name][s] = needs[name].get(s, False) or function
                    needs[name]
    os.makedirs(a.out, exist_ok=True)
    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        said = list(pool.map(lambda n: make(a.zig, a.out, a.arch, paths[n], needs[n], a.own), sorted(needs)))
    print("\n".join(said) or "nothing is missing")
    return any("FAILED" in s for s in said)


if __name__ == "__main__":
    sys.exit(main())
