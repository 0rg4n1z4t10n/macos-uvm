# The options of macOS's mount_virtiofs, the words its driver uses about caches, and what sits in the kernel under its name.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"
strings -a /sbin/mount_virtiofs | grep -iE "usage|^-|option|cache|sync|^no|tag" | head -30
python3 - <<'P'
import mmap, re, struct
f = open("/System/Library/KernelCollections/BootKernelExtensions.kc", "rb"); m = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
def cmds(at):
    n = struct.unpack_from("<I", m, at + 16)[0]; p = at + 32
    for _ in range(n):
        c, s = struct.unpack_from("<II", m, p); yield c, p; p += s
for c, p in cmds(0):
    if c != 0x80000035: continue
    va, off, name = struct.unpack_from("<QQI", m, p + 8); name = m[p + name:m.find(b"\0", p + name)].decode()
    if "irtIO" not in name: continue
    print("==", name)
    for c2, q in cmds(off):
        if c2 != 0x19: continue
        for i in range(struct.unpack_from("<I", m, q + 64)[0]):
            s = q + 72 + 80 * i; sect = m[s:s + 16].rstrip(b"\0"); size, o = struct.unpack_from("<QI", m, s + 40)
            if sect == b"__cstring" or sect == b"__os_log":
                words = [w.decode("ascii", "replace") for w in m[o:o + size].split(b"\0") if w]
                pick = [w for w in words if re.search(r"fuse|virtiofs|inval|cache|stale|notif|dax|VFS|vnode|mount", w, re.I)]
                print(sect.decode(), len(words), "strings,", len(pick), "about files:"); print("\n".join("  " + w[:110] for w in pick[:70]))
P
