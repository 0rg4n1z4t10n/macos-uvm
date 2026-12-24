#!/usr/bin/env python3
"""Let programs with our entitlement name network interfaces, beside those with Apple's: changes a kernel
collection that is started directly (kcboot), so that nothing checks its signature.

netkey.py KERNEL_COLLECTION KEY

IONetworkingFamily asks IOUserClient::copyClientEntitlement for Apple's entitlement in two places. Both
calls go to a few instructions put into the unused end of its code instead, which ask for ours if the
program doesn't have Apple's.
"""
import mmap, struct, sys

APPLE = b"com.apple.networking.ionetworkstack.user-client\0"
LEA_RSI, CALL = b"\x48\x8d\x35", 0xE8


def segments(m):
    count, at = struct.unpack_from("<I", m, 16)[0], 32
    for _ in range(count):
        cmd, size = struct.unpack_from("<2I", m, at)
        if cmd == 0x19:
            address, _, offset, length, _, prot = struct.unpack_from("<4Q2I", m, at + 24)
            yield address, offset, length, prot
        at += size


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
        address, offset, length, _ = seg
        used = len(m[offset:offset + length].rstrip(b"\0"))
        where = (used + 31) & ~15
        code = stub(address + where, apple, address + where + 32, found[0][1])
        if where + 32 + len(key) > length:
            sys.exit("%s: no room after the driver's code" % path)
        m[offset + where:offset + where + 32 + len(key)] = code + key
        for call, _ in found:
            m[call + 1:call + 5] = struct.pack("<i", offset + where - (call + 5))
    print("%s: %d checks accept %s too" % (path, len(found), key[:-1].decode()))


main(*sys.argv[1:])
