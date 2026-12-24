#!/usr/bin/env python3
"""Which drivers on the system volume come with their program: kexts.py [FILE_WITH_BUNDLE_NAMES]. Per driver the
program's size and processor types, then a count; with FILE, what those bundles have."""
import glob, os, plistlib, struct, sys

TYPES = {0x01000007: "x86_64", 0x0100000C: "arm64"}
ASKED = """AppleVirtualPlatform AppleARMPlatform AppleARMGIC AppleS8000AES AppleVPKeyStore AppleImage4 AppleMobileFileIntegrity apfs corecrypto
AppleVirtIO AppleVirtIOStorage HFS IONetworkingFamily IOStorageFamily IOPCIFamily Sandbox AppleFileSystemDriver""".split()

def kinds(path):
    with open(path, "rb") as f:
        head = f.read(4096)
    def one(cpu, sub):
        return TYPES.get(cpu, hex(cpu)) + ("e" if cpu == 0x0100000C and sub & 0xFF == 2 else "")
    if head[:4] == b"\xca\xfe\xba\xbe":
        return "+".join(one(*struct.unpack_from(">2I", head, 8 + 20 * i)) for i in range(struct.unpack_from(">I", head, 4)[0]))
    if head[:4] == b"\xcf\xfa\xed\xfe":
        return one(*struct.unpack_from("<2I", head, 4))
    return "?" + head[:4].hex()

found = {}
for top in ("/System/Library/Extensions", "/System/Library/DriverExtensions"):
    for path in glob.glob(top + "/**/*.kext", recursive=True):
        for base in (path + "/Contents", path):
            if os.path.exists(base + "/Info.plist"):
                try:
                    info = plistlib.load(open(base + "/Info.plist", "rb"))
                except Exception as e:
                    print("unreadable:", path, e)
                    break
                name = info.get("CFBundleExecutable")
                if not name:
                    state = "names no program"
                else:
                    program = next((p for p in (base + "/MacOS/" + name, base + "/" + name) if os.path.exists(p)), None)
                    state = "%s, %d bytes" % (kinds(program), os.path.getsize(program)) if program else "program missing"
                found[info.get("CFBundleIdentifier", path)] = path, state
                break
def short(state):
    return state.split(",")[0]
count = {}
for _, state in found.values():
    count[short(state)] = count.get(short(state), 0) + 1
print("%d drivers: %s" % (len(found), ", ".join("%s: %d" % c for c in sorted(count.items(), key=lambda c: -c[1]))))
for want in ASKED:
    hits = [(i, p, s) for i, (p, s) in found.items() if os.path.basename(p) == want + ".kext"]
    print("\n".join("%-26s %s (%s)" % (want, s, i) for i, _, s in hits) or "%-26s no such driver" % want)
if len(sys.argv) > 1:
    names = open(sys.argv[1]).read().split()
    print("of this Mac's %d loaded into its own collection:" % len(names))
    groups = {}
    for n in names:
        groups.setdefault(short(found[n][1]) if n in found else "not on the system volume", []).append(n)
    for state, group in sorted(groups.items(), key=lambda g: -len(g[1])):
        print("  %s: %d: %s" % (state, len(group), " ".join(group)))
