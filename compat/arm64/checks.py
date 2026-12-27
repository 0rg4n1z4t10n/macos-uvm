#!/usr/bin/env python3
"""checks.py IMAGES VERSION...: in each version's kernel for a virtual Mac, which functions ask for system protection (csr_check and what stands on it), which can stop the system, and who speaks of trusted code, RAM disks and
the kind of release. Prints names, places, flags and the messages of those functions. Runs nothing of Apple's and keeps nothing of it."""
import bisect, json, plistlib, re, struct, sys, tempfile
import numpy as np
from facts import unwrap
from image import Image
from others import Kernel

TEXTS = re.compile(r"(?i)trust ?cache|library cache|shared cache|protected device|osreleasetype|release ?type|rootvp|ram ?disk|md0|rootless|platform sandbox|initproc|launchd|authenticated.root|SIP\b|is_restore|not platform|unsigned|kill.*pid")
ASKED = ("_csr_check", "_csr_get_active_config", "_bsd_rooted_ramdisk", "_vfs_context_is_restore", "_rootless_check", "_PE_i_can_has_debugger", "_os_variant_has_internal_diagnostics")


class Code(Kernel):
    def __init__(self, k):
        super().__init__(k)
        self.begin, self.calls, self.refs, self.stubs = [], {}, {}, {}
        for a, b, va, name, seg in self.segments:
            if seg != "__TEXT_EXEC" or not name.endswith(("com.apple.kernel", "Sandbox", ".sandbox", "MobileFileIntegrity", "AppleSystemPolicy", "CoreTrust", "AppleVirtualPlatform")) and name != "com.apple.security.sandbox":
                continue
            w = np.frombuffer(k, "<u4", (b - a) // 4, a)
            pro = np.nonzero((w == 0xD503237F) | (w == 0xD503233F))[0]
            begin = sorted({va + 4 * int(i) for i in pro} | {s for s in self.starts if va <= s < va + b - a})
            at = lambda v: begin[bisect.bisect_right(begin, v) - 1] if begin and v >= begin[0] else va
            for i in np.nonzero(w >> 26 == 0x25)[0]:
                i, imm = int(i), int(w[i]) & 0x3FFFFFF
                to = va + 4 * (i + (imm - (1 << 26) if imm >> 25 else imm))
                self.calls.setdefault(at(va + 4 * i), []).append((va + 4 * i, self.real(to)))
            for i in np.nonzero(w & 0x9F000000 == 0x90000000)[0]:
                i, x = int(i), int(w[i])
                imm = (x >> 5 & 0x7FFFF) << 2 | x >> 29 & 3
                page = ((va + 4 * i) & ~0xFFF) + ((imm - (1 << 21) if imm >> 20 else imm) << 12)
                for j in range(i + 1, min(i + 9, len(w))):
                    y = int(w[j])
                    if y & 0xFFC003E0 == 0x91000000 | (x & 31) << 5:
                        t = self.offset(page + (y >> 10 & 0xFFF))
                        s = k[t:t + 200].split(b"\0")[0] if t else b""
                        if 5 < len(s) and all(32 <= c < 127 or c in (9, 10) for c in s):
                            self.refs.setdefault(at(va + 4 * i), []).append(s.decode())
                        break
        self.by = {}
        for f, cs in self.calls.items():
            for _, t in cs:
                self.by.setdefault(t, set()).add(f)

    def real(self, to):
        """Through a stub to what it leads to."""
        if to in self.stubs:
            return self.stubs[to]
        o, out = self.offset(to), to
        if o is not None:
            a, b, c, d = struct.unpack_from("<4I", self.k, o)
            if a & 0x9F00001F == 0x90000011 and b & 0xFFC003FF == 0x91000231 and c == 0xF9400230:
                imm = (a >> 5 & 0x7FFFF) << 2 | a >> 29 & 3
                g = self.offset((to & ~0xFFF) + ((imm - (1 << 21) if imm >> 20 else imm) << 12) + (b >> 10 & 0xFFF))
                if g:
                    out = self.base + (struct.unpack_from("<Q", self.k, g)[0] & 0x3FFFFFFF)
        self.stubs[to] = out
        return out

    def name(self, v):
        i = bisect.bisect_right(self.starts, v) - 1
        if i >= 0 and v - self.starts[i] < 0x40:
            return self.names[i]
        return "f%x" % (v - self.base)

    def flag(self, at):
        o = self.offset(at)
        for i in range(1, 8):
            w, = struct.unpack_from("<I", self.k, o - 4 * i)
            if w & 0xFFE0001F == 0x52800000:
                return "%#x" % (w >> 5 & 0xFFFF)
            if w & 0x7F80001F == 0x32000000:
                return "bits %x" % w
        return "?"


def main():
    images, show = json.load(open(sys.argv[1])), []
    if sys.argv[-1].startswith("show="):
        show = sys.argv.pop()[5:].split(",")
    for version in sys.argv[2:]:
        im = Image(next(e["url"] for e in images if e["version"] == version))
        man = next(i["Manifest"] for i in plistlib.loads(im.file("BuildManifest.plist"))["BuildIdentities"] if i["Info"]["DeviceClass"].lower() == "vma2macosap")
        with tempfile.TemporaryDirectory() as d:
            c = Code(unwrap(im.file(man["KernelCache"]["Info"]["Path"]), d, "k").read_bytes())
        print("=====", version, len(c.calls), "functions", flush=True)
        ids = {n: v for v, n in zip(c.starts, c.names) if n in ASKED or n in ("_panic", "_panic_with_options", "_panic_with_options_and_initiator")}
        asked = {v: n for n, v in ids.items() if n in ASKED}
        stops = {v for n, v in ids.items() if n.startswith("_panic")}
        print({n: len(c.by.get(v, ())) for n, v in ids.items()})
        for f in sorted(c.calls) if show else ():
            if c.name(f) not in show and not any(x.split("~")[1] in t for x in show if "~" in x for t in c.refs.get(f, [])):
                continue
            print("##", c.name(f), "called by", [c.name(x) for x in c.by.get(f, ())][:8], "\n   calls", " ".join("%s%s" % (c.name(t), "(" + c.flag(at) + ")" if t == ids.get("_csr_check") else "") for at, t in c.calls[f]), "\n   says", " ; ".join(c.refs.get(f, [])))
        for f in sorted(c.calls) if not show else ():
            who = {asked[t] + "(" + (c.flag(at) if t == ids.get("_csr_check") else "") + ")" for at, t in c.calls[f] if t in asked}
            words = [t for t in c.refs.get(f, []) if TEXTS.search(t)]
            stop = any(t in stops for _, t in c.calls[f])
            if who - {"_PE_i_can_has_debugger()"} or words:
                print(c.name(f), "STOPS" if stop else "", " ".join(sorted(who)), "<-", ",".join(sorted(c.name(x) for x in c.by.get(f, ()))[:5]), "|", " ; ".join(dict.fromkeys(x.strip()[:150] for x in (words or c.refs.get(f, [])[:4]))))


if __name__ == "__main__":
    main()
