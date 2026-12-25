"""check.py COMMAND ...: the checks that check.sh runs. APPLE and OURS are XNU source trees that differ
only in the crypto headers, BUILD is the object directory of a finished kernel build.

compile TREE BUILD OUT [JOBS]     recompile every kernel file that includes one of the headers
objects DIR DIR                   compare the results
layout APPLE OURS BUILD           compare every type, constant, prototype and macro of our headers
similar APPLE OURS                look for lines that are also in Apple's files; prints only our lines"""
import concurrent.futures
import difflib
import json
import os
import re
import subprocess
import sys

HEADERS = "EXTERNAL_HEADERS/corecrypto"
INTERNAL = ["osfmk/corecrypto/ccdrbg_internal.h", "osfmk/corecrypto/ccmode_gcm_internal.h"]
DROP = {"-g", "-c", "-MD", "-MMD", "-MP"}
DROP_WITH_VALUE = {"-MF", "-MT", "-MJ", "-o"}
SOURCE = re.compile(r"\.(c|cc|cpp|m|s|S)$")

# cc_load*_be and cc_store*_be are compiler built-ins in our headers, so these are scheduled differently.
BYTE_ORDER = {"ccdigest_final_64be.o", "ccmode_gcm_gf_mult.o"}

# XNU only passes these on, so their fields are our own; Apple's corecrypto needs the same size.
OWN_FIELDS = {"ccchacha20_ctx", "ccpoly1305_ctx", "ccchacha20poly1305_ctx"}

# An include, a constant, and a declaration without a single name of its own.
FREE_OF_CHOICE = re.compile(r"#include <corecrypto/\w+\.h>$|#define \w+ \d+$|extern const struct \w+ ccsha256_ltc_di;$")


class Build:
    def __init__(self, obj):
        self.obj = os.path.realpath(obj)
        self.entries = []
        roots = set()
        for folder, _, files in os.walk(self.obj):
            for name in files:
                deps = os.path.join(folder, name[:-7] + ".d")
                if not name.endswith(".o.json") or not os.path.exists(deps):
                    continue
                found = re.findall(rf"(/\S+)/{HEADERS}/", open(deps).read())
                if found:
                    roots.update(found)
                    self.entries.append(json.loads(open(os.path.join(folder, name)).read().strip().rstrip(",")))
        if len(roots) != 1:
            sys.exit(f"{obj}: expected objects built from one source tree, found {sorted(roots)}")
        self.root = roots.pop()

    def command(self, entry, tree):
        args, skip, source = [], False, None
        for a in entry["arguments"]:
            if skip or a in DROP:
                skip = False
            elif a in DROP_WITH_VALUE:
                skip = True
            elif SOURCE.search(a) and not a.startswith("-") and source is None:
                source = a
            else:
                args.append(a)
        args = [a.replace(self.root, tree) for a in args]
        source = os.path.join(entry["directory"], source.replace(self.root, tree))
        if "-xc++" not in args:
            args = [a for a in args if a != "-xc"]
        return args + [f"-ffile-prefix-map={tree}=/xnu", "-g0"], source

    def kernel_c(self, tree):
        entry = next(e for e in self.entries if e["output"] == "cccbc.o")
        args, _ = self.command(entry, tree)
        return args + [f"-I{tree}/osfmk/corecrypto"], entry["directory"]


def compile_all(tree, obj, out, jobs="3"):
    tree, out = os.path.realpath(tree), os.path.realpath(out)
    build = Build(obj)
    os.makedirs(out, exist_ok=True)

    def one(entry):
        key = os.path.relpath(entry["directory"], build.obj).replace("/", "_") + "_" + entry["output"]
        args, source = build.command(entry, tree)
        if not os.path.exists(source):
            return key, "not in this source tree"
        r = subprocess.run(args + ["-c", source, "-o", os.path.join(out, key)], cwd=entry["directory"],
                           capture_output=True, text=True, errors="replace")
        if r.returncode:
            print("\n".join([l for l in r.stderr.splitlines() if "error:" in l][:3]))
        return key, "failed" if r.returncode else "compiled"

    count = {}
    with concurrent.futures.ThreadPoolExecutor(int(jobs)) as pool:
        for key, result in pool.map(one, build.entries):
            count[result] = count.get(result, 0) + 1
            if result != "compiled":
                print(f"{key}: {result}")
    print(", ".join(f"{n} {k}" for k, n in count.items()))
    return "failed" in count


def objects(a, b):
    names = sorted(set(os.listdir(a)) | set(os.listdir(b)))
    same, bad = 0, 0
    for name in names:
        try:
            if open(f"{a}/{name}", "rb").read() == open(f"{b}/{name}", "rb").read():
                same += 1
                continue
        except FileNotFoundError:
            pass
        expected = any(name.endswith("_" + n) for n in BYTE_ORDER)
        bad += not expected
        print(f"{name}: {'differs in how bytes are swapped, as expected' if expected else 'DIFFERS'}")
    print(f"{same} of {len(names)} object files are identical")
    return bad or not same


def run(args, cwd, **kw):
    return subprocess.run(args, cwd=cwd, capture_output=True, text=True, errors="replace", **kw)


def declared(tree, args, cwd, includes):
    """What our own headers declare, from the compiler's syntax tree and macro table."""
    marks = (f"/{HEADERS}/", *("/" + i for i in INTERNAL))
    r = run(args + ["-xc++", "-std=gnu++17", "-fsyntax-only", "-Xclang", "-ast-dump=json", "-"], cwd, input=includes)
    if r.returncode:
        sys.exit(r.stderr[:2000])
    records, enumerators, functions, variables, types = {}, [], [], [], []
    where = ""

    def walk(nodes):
        nonlocal where
        for n in nodes:
            loc = n.get("loc", {})
            loc = loc.get("spellingLoc", loc)
            where = loc.get("file", where)
            for part in (n.get("range", {}).get("begin", {}), n.get("range", {}).get("end", {})):
                part = part.get("expansionLoc", part)
                expansion = n.get("loc", {}).get("expansionLoc", {}).get("file")
                where = expansion or part.get("file", where)
            kind, name, inner = n["kind"], n.get("name"), n.get("inner", [])
            if kind == "LinkageSpecDecl":
                walk(inner)
                continue
            if not any(m in where for m in marks):
                continue
            if kind == "CXXRecordDecl" and n.get("completeDefinition"):
                fields = [f["name"] for f in inner if f["kind"] == "FieldDecl"]
                if name:
                    records[name] = fields
                else:
                    pending.append(fields)
            elif kind == "TypedefDecl":
                if not name.startswith("uvm_"):
                    types.append(name)
                if pending and name not in records:
                    records[name] = pending.pop()
            elif kind == "EnumDecl":
                enumerators.extend(e["name"] for e in inner if e["kind"] == "EnumConstantDecl")
            elif kind == "FunctionDecl" and not name.startswith("__builtin"):
                functions.append(name)
            elif kind == "VarDecl":
                variables.append(name)

    pending = []
    walk(json.loads(r.stdout)["inner"])
    macros = []
    for folder in (f"{tree}/{HEADERS}", *(f"{tree}/{i}" for i in INTERNAL)):
        for path in [folder] if folder.endswith(".h") else [f"{folder}/{f}" for f in sorted(os.listdir(folder))]:
            macros += re.findall(r"^#define (?!UVM_)(\w+)(?![(\w])[ ]\S", open(path).read(), re.M)
    return records, sorted(set(enumerators)), sorted(set(functions)), variables, sorted(set(types)), sorted(set(macros))


def layout(apple, ours, obj):
    apple, ours = os.path.realpath(apple), os.path.realpath(ours)
    build = Build(obj)
    args, cwd = build.kernel_c(ours)
    headers = sorted(os.listdir(f"{ours}/{HEADERS}"))
    includes = "".join(f"#include <corecrypto/{h}>\n" for h in headers) + \
        "".join(f'#include "{os.path.basename(i)}"\n' for i in INTERNAL)
    records, enumerators, functions, variables, types, macros = declared(ours, args, cwd, includes)
    items = []
    for name, fields in records.items():
        tag = name if name in types else f"struct {name}"
        items += [(f"sizeof({name})", "n", f"sizeof({tag})"), (f"alignof({name})", "n", f"alignof({tag})")]
        for f in () if name in OWN_FIELDS else fields:
            items += [(f"offset of {name}.{f}", "n", f"__builtin_offsetof({tag}, {f})"),
                      (f"type of {name}.{f}", "t", f"decltype({name}::{f})")]
    items += [(f"value of {e}", "n", f"(long long){e}") for e in enumerators]
    items += [(f"type of {f}", "t", f"decltype(&{f})") for f in functions + variables]
    items += [(f"type {t}", "t", t) for t in types]
    items += [(f"value of {m}", "m", m) for m in macros]

    def text(i, item):
        _, kind, what = item
        if kind == "n":
            return f"long long probe_{i}_n = {what};"
        if kind == "t":
            return f"void probe_{i}_t(uvm_tag<{what}>) {{}}"
        return (f"#ifdef {what}\n__typeof__(+({what})) probe_{i}_n = +({what});\n"
                f"void probe_{i}_t(uvm_tag<decltype(probe_{i}_n)>) {{}}\n#endif")

    def facts(tree, skip):
        args, cwd = build.kernel_c(tree)
        source = includes + "template <class T> struct uvm_tag {};\n"
        for i, item in enumerate(items):
            if i not in skip:
                source += "".join(f'#line {i + 1} "PROBE"\n{l}\n' for l in text(i, item).split("\n"))
        return run(args + ["-xc++", "-std=gnu++17", "-S", "-O1", "-o", "-", "-"], cwd, input=source)

    # Macros that are attributes, storage classes or annotations have no value to compare.
    errors = {int(m) - 1 for m in re.findall(r"^PROBE:(\d+):\d+: error", facts(ours, ()).stderr, re.M)}
    skip = {i for i in errors if items[i][1] == "m"}
    result = {}
    for tree in (ours, apple):
        r = facts(tree, skip)
        if r.returncode:
            for i in sorted({int(m) - 1 for m in re.findall(r"^PROBE:(\d+):\d+: error", r.stderr, re.M)}):
                print("not in this tree: " + items[i][0])
            sys.exit(f"the layout probe does not compile against {tree}")
        found = {}
        strings = dict(re.findall(r'^(L_\.str[.\d]*):.*\n\s+\.asciz\s+(".*")', r.stdout, re.M))
        for name, body in re.findall(r"^_(?:_Z\w*?)?(probe_\d+_[nt]\w*):.*\n((?:\s+\.(?:quad|long|short|byte|asciz|ascii).*\n)*)",
                                     r.stdout, re.M):
            value = " ".join(body.split())
            found[re.match(r"probe_\d+_[nt]", name).group()] = (name, strings.get(value[6:], value))
        for name in re.findall(r"^\.(?:globl|zerofill).*?_(probe_\d+_n)\b", r.stdout, re.M):
            found.setdefault(name, (name, "0"))
        result[tree] = found
    a, b = result[apple], result[ours]
    bad = 0
    for key in sorted(set(a) | set(b)):
        if a.get(key) != b.get(key):
            i = int(re.search(r"\d+", key).group())
            print(f"DIFFERS: {items[i][0]}: Apple {a.get(key)}, ours {b.get(key)}")
            bad += 1
    print(f"{len(b)} facts compared ({len(records)} structures, {len(functions)} prototypes, "
          f"{len(enumerators)} enumerators, {len(macros) - len(skip)} constants), {bad} differ")
    print("macros without a value, covered by the object comparison: " + " ".join(items[i][2] for i in sorted(skip)))

    probe = os.path.join(os.path.dirname(os.path.realpath(__file__)), "macros.c")
    asm = {}
    for tree in (apple, ours):
        args, cwd = build.kernel_c(tree)
        r = run(args + ["-S", "-o", "-", "-xc", probe], cwd)
        if r.returncode:
            sys.exit(r.stderr[:2000])
        asm[tree] = {m[0]: m[1] for m in re.findall(r"^_(\w+):(.*?)(?=^_\w+:|\Z)", re.sub(r"\s*##.*|^\s*;.*", "", r.stdout, flags=re.M),
                                                    re.M | re.S)}
    different = [k for k in asm[apple] if normal(asm[apple][k]) != normal(asm[ours].get(k, ""))]
    for k in different:
        print(f"DIFFERS: macros.c {k}")
    print(f"{len(asm[ours])} functions and tables of macros.c compared, {len(different)} differ")
    return bad or different or not b


def normal(text):
    return re.sub(r"\bL(BB\d+|func_\w+?\d+|_\.str)[_.\d]*", "L", text).split()


def similar(apple, ours):
    def lines(path):
        return [" ".join(l.split()) for l in open(path, errors="replace")]

    theirs = [f"{apple}/{HEADERS}/{f}" for f in sorted(os.listdir(f"{apple}/{HEADERS}")) if f.endswith(".h")]
    theirs += [f"{apple}/{i}" for i in INTERNAL]
    known = {l for p in theirs for l in lines(p)}
    total = shared = 0
    bad, forced = [], []
    for path in [f"{ours}/{HEADERS}/{f}" for f in sorted(os.listdir(f"{ours}/{HEADERS}"))] + [f"{ours}/{i}" for i in INTERNAL]:
        other = f"{apple}/{os.path.relpath(path, ours)}"
        text = [l for l in lines(path) if l]
        total += len(text)
        same = [l for l in text if l in known]
        shared += len(same)
        ratio = difflib.SequenceMatcher(None, text, [l for l in lines(other) if l], False).ratio()
        print(f"{os.path.basename(path)}: {len(text)} lines, {len(same)} also in Apple's files, "
              f"similarity of the file as a whole {ratio:.2f}")
        for l in same:
            if len(l) > 40:
                (forced if FREE_OF_CHOICE.match(l) else bad).append(f"{os.path.basename(path)}: {l}")
    print(f"{shared} of {total} lines are also in Apple's files, braces and #endif included; {len(forced)} are longer "
          f"than 40 characters and allow no other form, {len(bad)} more are longer than 40 characters")
    print("\n".join([l for l in forced if "#" not in l] + bad))
    return bad


if __name__ == "__main__":
    commands = {"compile": compile_all, "objects": objects, "layout": layout, "similar": similar}
    if len(sys.argv) < 3 or sys.argv[1] not in commands:
        sys.exit(__doc__)
    sys.exit(1 if commands[sys.argv[1]](*sys.argv[2:]) else 0)
