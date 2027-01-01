#!/bin/bash
# on-linux.sh ENGINE.a VMM OUT: from a Mac's build of the engine and of the VMM with it, OUT as build-mac.sh gives it, but for Linux. So a change to our C
# parts needs no Mac: make -C vmm/hv ENGINE=OUT ARCH=arm64 GUEST_CC=/usr/bin/clang build/uvm-vmm-core with packaging/linux/bin in PATH, TREE and ZIG set, and LD64, Apple's linker as conda-forge builds it (LLVM's breaks the selectors in Swift's part). Which library has which symbol is read from
# the Mac's VMM, so a new call of a function that it doesn't use yet has to be named in EXTRA, as "library symbol", one a line.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) top=$(cd "$(dirname "$0")/../.." && pwd)
engine=$(readlink -f "$1") vmm=$(readlink -f "$2")
. "$here/source.sh"
mkdir -p "$3/lib" && out=$(cd "$3" && pwd)
[ -d "$out/include" ] || { hh=$(engine_source "$out/source"); cp -R "$hh/Sources/CEngine/include" "$out/include"; }
cp "$engine" "$out/engine.a"
python3 - "$vmm" "$out/lib" "${EXTRA:-}" << 'END'
import collections, pathlib, re, subprocess, sys
vmm, out, extra = sys.argv[1], pathlib.Path(sys.argv[2]), sys.argv[3]
paths = {pathlib.Path(p).name.removesuffix(".dylib").split(".")[0]: (p, "weak" in rest) for p, rest in
         re.findall(r"^\t(\S+) \((.*)\)$", subprocess.run(["llvm-objdump", "--macho", "--dylibs-used", vmm], capture_output=True, text=True, check=True).stdout, re.M)}
names = collections.defaultdict(set)
for line in subprocess.run(["llvm-nm", "-mu", vmm], capture_output=True, text=True, check=True).stdout.splitlines():
    m = re.search(r"external (\S+) \(from (\S+?)\)", line)
    if m:
        names[m[2].split(".")[0]].add(m[1])
for line in filter(None, extra.splitlines()):
    names[line.split()[0]].add(line.split()[1])
flags = []
for name, (path, weak) in paths.items():
    (out / (name + ".tbd")).write_text("--- !tapi-tbd\ntbd-version: 4\ntargets: [ arm64-macos, arm64e-macos ]\ninstall-name: '%s'\nexports:\n  - targets: [ arm64-macos, arm64e-macos ]\n    symbols: [ %s ]\n...\n"
                                       % (path, ", ".join("'%s'" % n for n in sorted(names[name]))))
    flags.append(("-weak_library" if weak else "") + " " + str(out / (name + ".tbd")))
(out / "flags").write_text(" ".join(flags).strip() + "\n")
END
cat > "$out/cc" << END
#!/bin/sh
exec "$top/packaging/linux/bin/clang" -arch arm64 -mmacosx-version-min=15.0 -mcpu=apple_m1 -Wno-error=incompatible-pointer-types "\$@"
END
cat > "$out/link" << END
#!/bin/bash
set -euo pipefail
objects=() out=
while [ \$# -gt 0 ]; do case \$1 in -framework) shift ;; -o) out=\$2; shift ;; *) objects+=("\$1") ;; esac; shift; done
exec "\${LD64:?}" -arch arm64 -platform_version macos 15.0 26.5 -fixup_chains -headerpad 0x400 -ignore_auto_link -o "\$out" "\${objects[@]}" "$out/engine.a" "$out/lib/older.o" \$(cat "$out/lib/flags")
END
chmod +x "$out/cc" "$out/link"
# Swift's additions for macOS 12 and older, which the engine asks for by these names; the VMM needs macOS 15.
"$out/cc" -c -x c - -o "$out/lib/older.o" << 'END'
char concurrency[1] __asm__("__swift_FORCE_LOAD_$_swiftCompatibilityConcurrency"), older[1] __asm__("__swift_FORCE_LOAD_$_swiftCompatibility56");
END
