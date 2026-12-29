#!/usr/bin/env python3
"""recovery-facts.py VERSION: what recovery's own start program may do to the system, read from Apple's image: the launchd jobs and scripts that start it, and the names in it that have to do with
power, modes and arguments. It runs nothing of Apple's and keeps nothing. It runs in the folder that boot-test-picker.yml puts together."""
import json, os, plistlib, re, subprocess, sys, tempfile
sys.path.insert(0, os.getcwd())
from apfs import Disk, Volume
from catalogue import Apfs, sealed_disk, thin
from image import Image

v = sys.argv[1]
updates = {x["version"]: x["update"] for x in json.load(open("../recoveries.json"))["recoveries"] if x.get("update")}
e = next((e for e in json.load(open("images.json")) if e["version"] == v), None)
if v in updates:
    d = tempfile.mkdtemp(); lst = os.path.join(d, "l.json"); json.dump([x for x in [e] if x] + [{"version": v, "build": "", "url": updates[v]}], open(lst, "w"))
    subprocess.run([sys.executable, "recovery.py", lst, v, os.path.join(d, "r.dmg")], check=True, stdout=subprocess.DEVNULL)
    b = open(os.path.join(d, "r.dmg"), "rb").read(); s = Apfs(Volume(Disk(lambda at, n: b[at:at + n], 0, len(b))))
else:
    im = Image(e["url"]); ids = plistlib.loads(im.file("BuildManifest.plist"))["BuildIdentities"]
    s = Apfs(Volume(sealed_disk(im, im.under + next(i["Manifest"]["BaseSystem"]["Info"]["Path"] for i in ids if i["Info"]["DeviceClass"].lower() == "vma2macosap" and "BaseSystem" in i["Manifest"]))))

print("==", v, "CDIS:", *s.list("System/Installation/CDIS"))
ABOUT = re.compile(rb"CDIS|Springboard|recoveryos|launchprogress|OSInstaller|Install", re.I)
for f in ("System/Library/LaunchDaemons", "System/Library/LaunchAgents"):
    for n in s.list(f):
        raw = s.read(f + "/" + n)
        try: j = plistlib.loads(raw)
        except Exception: continue
        text = json.dumps(j, default=str).encode()
        if ABOUT.search(text): print("job", n, json.dumps({k: j[k] for k in ("Program", "ProgramArguments", "RunAtLoad", "KeepAlive", "LaunchEvents", "EnvironmentVariables", "LimitLoadToSessionType") if k in j}, default=str)[:400])
import capstone, struct


class Program:
    """Names only: for each of a program's own methods the texts, selectors and functions of others that its code names, in their order."""
    def __init__(self, b):
        self.b, self.sections, self.fixups = b, [], None
        p = 32
        for _ in range(struct.unpack_from("<I", b, 16)[0]):
            k, n = struct.unpack_from("<2I", b, p)
            if k == 0x19:
                for i in range(struct.unpack_from("<I", b, p + 64)[0]):
                    q = p + 72 + 80 * i
                    self.sections.append((b[q:q + 16].rstrip(b"\0").decode(), *struct.unpack_from("<2QI", b, q + 32)))
                if b[p + 8:p + 24].rstrip(b"\0") == b"__TEXT": self.base, = struct.unpack_from("<Q", b, p + 24)
            if k == 0x80000034: self.fixups = struct.unpack_from("<I", b, p + 8)[0]
            if k == 0x26: self.starts = struct.unpack_from("<2I", b, p + 8)
            p += n
        self.names = self.imports()

    def sect(self, a): return next((s for s in self.sections if s[1] <= a < s[1] + s[2]), None)
    def at(self, a):
        s = self.sect(a)
        return s and s[3] and a - s[1] + s[3]
    def text(self, a):
        o = self.at(a)
        return self.b[o:self.b.index(b"\0", o)].decode("utf-8", "replace") if o else None

    def imports(self):
        if not self.fixups: return []
        b, f = self.b, self.fixups; _, _, imp, sym, n, form, _ = struct.unpack_from("<7I", b, f)
        size = {1: 4, 2: 8, 3: 16}[form]; out = []
        for i in range(n):
            w, = struct.unpack_from("<Q" if form == 3 else "<I", b, f + imp + size * i)
            o = f + sym + ((w >> 32) if form == 3 else (w >> 9)); out.append(b[o:b.index(b"\0", o)].decode())
        return out

    def pointer(self, a):
        """What a slot of data holds: a name of another library's, or an address of this program."""
        o = self.at(a)
        if not o: return None
        w, = struct.unpack_from("<Q", self.b, o); auth = w >> 63
        if w >> 62 & 1: n = w & 0xFFFFFF; return self.names[n] if n < len(self.names) else None
        t = w & 0xFFFFFFFF if auth else w & 0x7FFFFFFFFFF
        return t + self.base if t < self.base else t

    def told(self, a):
        s = self.sect(a)
        if not s: return None
        if s[0] in ("__cstring", "__oslogstring", "__objc_methname"): return repr(self.text(a)[:150])
        if s[0] == "__cfstring":
            t = self.pointer(a + 16)
            return "@" + repr(self.text(t)[:150]) if isinstance(t, int) and self.at(t) else None
        if s[0] in ("__objc_selrefs", "__got", "__auth_got", "__objc_classrefs", "__auth_ptr"):
            t = self.pointer(a)
            return t if isinstance(t, str) else "sel " + self.text(t) if isinstance(t, int) and self.at(t) else None

    def functions(self):
        o, n = self.starts; a, out, p = self.base, [], o
        while p < o + n:
            d = shift = 0
            while True:
                c = self.b[p]; p += 1; d |= (c & 127) << shift; shift += 7
                if c < 128: break
            if not d: break
            a += d; out.append(a)
        return out

    def stub(self, a):
        """The function of another library, or the selector, behind a stub."""
        s = self.sect(a)
        if not s or "stubs" not in s[0]: return None
        page = None
        for i in self.md.disasm(self.b[self.at(a):self.at(a) + 16], a):
            if i.mnemonic == "adrp": page = i.operands[1].imm
            elif page and i.mnemonic in ("ldr", "add"): return self.told(page + (i.operands[1].mem.disp if i.mnemonic == "ldr" else i.operands[2].imm))

    def walk(self):
        self.md = capstone.Cs(capstone.CS_ARCH_ARM64, capstone.CS_MODE_LITTLE_ENDIAN); self.md.detail = True; self.md.skipdata = True
        all = self.functions(); t = next(s for s in self.sections if s[0] == "__text"); t_end = t[1] + t[2]
        for f, e in zip(all, all[1:] + [t_end]):
            if not t[1] <= f < t_end: continue
            pages, names = {}, []
            for i in self.md.disasm(self.b[self.at(f):self.at(f) + e - f], f):
                if i.id == 0: continue
                x = None
                if i.mnemonic == "adrp": pages[i.operands[0].reg] = i.operands[1].imm
                elif i.mnemonic == "adr": x = self.told(i.operands[1].imm)
                elif i.mnemonic == "add" and len(i.operands) == 3 and i.operands[2].type == capstone.arm64.ARM64_OP_IMM and i.operands[1].reg in pages: x = self.told(pages[i.operands[1].reg] + i.operands[2].imm)
                elif i.mnemonic == "ldr" and i.operands[1].type == capstone.arm64.ARM64_OP_MEM and i.operands[1].mem.base in pages: x = self.told(pages[i.operands[1].mem.base] + i.operands[1].mem.disp)
                elif i.mnemonic in ("bl", "b"):
                    to = i.operands[0].imm; x = self.stub(to) or ("calls %#x" % (to - self.base) if to in all and to != f else None)
                if x and not re.search(r"_objc_(retain|release|autorelease|storeStrong|alloc)|_os_log|stack_chk", x): names.append(x)
            yield f - self.base, names


for p, about in (("System/Installation/CDIS/Recovery Springboard.app/Contents/MacOS/Recovery Springboard", r"shutdown|reboot|erminate|KeyRecovery|launchPath|FinishLaunching|BootMode|/sbin"),
                 ("System/Installation/CDIS/KeyRecoveryAssistant.app/Contents/MacOS/KeyRecoveryAssistant", r"_exit|exitWith|FinishLaunching|xitCode|erminate|no users|No users|volumes"),
                 ("System/Library/CoreServices/RecoveryOS Agent.app/Contents/MacOS/RecoveryOS Agent", r"Springboard|FinishLaunching|launch|CDIS")):
    b = thin(s.read(p)); print("--", p, len(b))
    if not b: continue
    try:
        for at, names in Program(b).walk():
            if any(re.search(about, n) for n in names): print("%#x:" % at, "; ".join(names)[:1800])
    except Exception as x: print("  not read:", repr(x))
for p in ("System/Installation/CDIS/KeyRecoveryAssistant.app/Contents/MacOS/KeyRecoveryAssistant", "System/Installation/CDIS/Recovery Springboard.app/Contents/MacOS/Recovery Springboard"):
    from catalogue import program
    r = program(s.read(p))[2]; print("services of", p.split("/")[-1], json.dumps({k: v for k, v in r.items() if "mach-lookup" in k or "recovery" in k.lower()}, default=str)[:1500])
