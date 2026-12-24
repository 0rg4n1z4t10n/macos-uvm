#!/usr/bin/env python3
"""Let programs with our entitlement name network interfaces, beside those with Apple's: changes a kernel
collection that is started directly (kcboot), so that nothing checks its signature.

netkey.py KERNEL_COLLECTION KEY

IONetworkingFamily asks IOUserClient::copyClientEntitlement for Apple's entitlement in two places. Both
calls go to a few instructions put into the unused end of a driver's code instead, which ask for ours if
the program doesn't have Apple's.
"""
import mmap, struct, sys

APPLE = b"com.apple.networking.ionetworkstack.user-client\0"
USED = ["com.apple.iokit." + n for n in ("IONetworkingFamily", "IOPCIFamily", "IOStorageFamily", "IOACPIFamily")] + [
    "com.apple.kec.corecrypto", "com.apple.kec.Libm", "com.apple.kec.pthread", "com.apple.filesystems.apfs"]
LEA_RSI, CALL = b"\x48\x8d\x35", 0xE8


def commands(m, header, wanted):
    count, at = struct.unpack_from("<I", m, header + 16)[0], header + 32
    for _ in range(count):
        cmd, size = struct.unpack_from("<2I", m, at)
        if cmd == wanted:
            yield at
        at += size


def segments(m, header=0):
    for at in commands(m, header, 0x19):
        address, _, offset, length, _, prot = struct.unpack_from("<4Q2I", m, at + 24)
        yield address, offset, length, prot


def room(m, size):
    """Zeros after the code of a driver that is always in use, in a page that holds code."""
    parts = {}
    for at in commands(m, 0, 0x80000035):
        header, name = struct.unpack_from("<QI", m, at + 16)
        parts[m[at + name:m.find(b"\0", at + name)].decode()] = header
    for kext in USED:
        for address, offset, length, prot in segments(m, parts[kext]) if kext in parts else ():
            used = len(m[offset:offset + length].rstrip(b"\0"))
            where = (used + 31) & ~15
            if prot & 4 and used and where + size <= length and (used - 1) >> 12 == (where + size - 1) >> 12:
                return address + where, offset + where, kext
    sys.exit("no room for the second check")


def calls(m, seg, target):
    """Calls that follow `lea rsi, [target]; mov rdi, <register>`, as file offset and address called."""
    address, offset, length, _ = seg
    code, i = m[offset:offset + length], -1
    while (i := code.find(LEA_RSI, i + 1)) >= 0 and i + 15 <= length:
        if address + i + 7 + struct.unpack_from("<i", code, i + 3)[0] != target:
            continue
        if code[i + 7:i + 9] not in (b"\x48\x89", b"\x4c\x89") or code[i + 10] != CALL:
            sys.exit("unknown code at %#x: %s" % (address + i, code[i:i + 16].hex()))
        yield offset + i + 10, address + i + 15 + struct.unpack_from("<i", code, i + 11)[0]


def stub(at, apple, ours, copy):
    def rel(to, after):
        return struct.pack("<i", to - (at + after))
    return (b"\x57" + LEA_RSI + rel(apple, 8) + b"\xe8" + rel(copy, 13) +  # push rdi; Apple's
            b"\x5f\x48\x85\xc0\x75\x0c" +  # pop rdi; test rax, rax; jne ret
            LEA_RSI + rel(ours, 26) + b"\xe9" + rel(copy, 31) + b"\xc3")  # ours; ret


def main(path, key):
    key = key.encode() + b"\0"
    with open(path, "r+b") as f, mmap.mmap(f.fileno(), 0) as m:
        segs = list(segments(m))
        at = m.find(APPLE)
        if at < 0:
            sys.exit("%s: the network driver's entitlement isn't in it" % path)
        apple = next(a + at - o for a, o, n, _ in segs if o <= at < o + n)
        seg, found = next(((s, c) for s in segs if s[3] & 4 for c in [list(calls(m, s, apple))] if c), (None, []))
        if not found or len({to for _, to in found}) != 1:
            sys.exit("%s: found %d checks of the entitlement" % (path, len(found)))
        to, at, kext = room(m, 32 + len(key))
        m[at:at + 32 + len(key)] = stub(to, apple, to + 32, found[0][1]) + key
        for call, _ in found:
            m[call + 1:call + 5] = struct.pack("<i", to - (seg[0] + call + 5 - seg[1]))
    print("%s: %d checks accept %s too, by code after %s's" % (path, len(found), key[:-1].decode(), kext))


main(*sys.argv[1:])
