#!/usr/bin/env python3
"""lzraven.c on streams that a small packer here makes: each kind of match and length, all of a block's borders, both filters, and broken input under the sanitizers.
Whether the format is understood rightly, only Apple's own files show: library-cache.py checks each page of theirs against its signature."""
import ctypes, os, random, struct, subprocess, sys, tempfile

BLOCK, TAIL, ONE = 512 << 10, 32, 1 << 14
rnd = random.Random(5)
AFTER, SINCE = (0, 0, 0, 2, 3, 1, 5, 1, 7, 4, 6, 8, 6, 8), (4, 3, 3, 2, 1, 2, 1, 2, 1, 0, 0, 0, 0, 0)


class Model:
    def __init__(self):
        self.table, self.last, self.size, self.state, self.seen = {}, [1] * 4, 0, 0, {}

    def flag(self, key, b):
        p = self.table.get(key, ONE // 2)
        self.table[key] = p - (p >> 5) if b else p + ((ONE - p) >> 5)
        return ("sym", p, ONE - p) if b else ("sym", 0, p)

    def nibble(self, key, s, rate):
        c = self.table.get(key)
        if c is None:
            c, sum = [], 0
            for i in range(16):
                sum += 4 if key[0] != "command" else 17 if i in ((0, 7, 8) if key[1] <= 8 else (0, 1, 2)) else 1
                c.append(sum * 256)
        below = c[s - 1] if s else 0
        self.table[key] = [x + (((32 * (j + 1) if j < s else ONE - 32 * (15 - j) + (1 << rate) - 1) - x) >> rate) for j, x in enumerate(c)]
        return "sym", below, c[s] - below


def length_of(m, kind, n, first, place):
    if n <= 9:
        return [m.nibble((kind, 1, first, place), n, 6)]
    if n == 330:
        return [m.nibble((kind, 1, first, place), 15, 6)]
    a, b = divmod(n + 150, 16)
    out = [m.nibble((kind, 1, first, place), min(a, 14), 6)]
    if a == 10:
        return out + [m.nibble((kind, 10), b, 6)]
    if a >= 14:
        out.append(m.nibble((kind, 14), a - 14, 6))
    return out + [m.nibble((kind, 2, place), b, 6)]


def packed(m, b, at, size):
    """One block, as the list of what its unpacker reads, then coded backwards."""
    change = size - m.size
    m.size = size
    v = (change << 1 if change >= 0 else (-change << 1) - 1) + 1
    n = v.bit_length() - 1
    ops = [(0, "bits", n, 5)] + ([(1, "bits", v - (1 << n), n)] if n else [])
    slot, pos, end, seen = len(ops), at, at + size - TAIL, m.seen
    todo = []
    if not at:
        todo.append(("bits", b[0], 8))
        pos = 1
    while pos < end:
        place, s = pos & 3, m.state
        best, how = 0, None
        for r in range(4):
            d = m.last[r]
            if d <= pos:
                n = 0
                while n < min(348, end - pos) and b[pos + n] == b[pos + n - d]:
                    n += 1
                if n >= 2 and n > best or n and not r and not best:
                    best, how = (n if n >= 2 else 1), r
        key = b[pos:pos + 4]
        d = pos - seen.get(key, pos)
        if d and how is None:
            n = 0
            while n < min(332, end - pos) and b[pos + n] == b[pos + n - d]:
                n += 1
            if n >= 2:
                best, how = n, "new"
        for q in range(pos, pos + max(best, 1)):
            seen[b[q:q + 4]] = q
        todo.append(m.flag(("flag", s, place), how is None))
        if how is None:
            top, high, low, since = b[pos - 1] >> 6, b[pos] >> 4, b[pos] & 15, SINCE[s]
            like = b[pos - m.last[0]] if since <= 2 else None
            todo.append(m.nibble(("high", place, top), high, 7) if like is None else m.nibble(("near", since, top, like >> 4), high, 6))
            todo.append(m.nibble(("low", place, top, high), low, 7) if like is None or like >> 4 != high else m.nibble(("nearlow", since, like & 15), low, 6))
            m.state = AFTER[s]
            pos += 1
            continue
        if how == "new":
            w = d - 1
            if w < 256:
                command, x, y, more = 0, w >> 4, w & 15, []
            else:
                width = w.bit_length() - 5
                command, y = width >> 2, w & 15
                x = (width & 3) << 2 | (w >> width + 2) & 3
                more = [("bits", w >> 4 & (1 << width - 2) - 1, width - 2)]
            todo.append(m.nibble(("command", s), command, 6))
            todo += length_of(m, "match", best - 2, command, place) + [m.nibble(("distance", command, 0), x, 7), m.nibble(("distance", command, 1), y, 7)] + more
            m.last = [d] + m.last[:3]
        else:
            command = 7 if best == 1 else (8 if best <= 17 else 12) + how
            todo.append(m.nibble(("command", s), command, 6))
            if command >= 12:
                todo += length_of(m, "repeat", best - 18, 0, place)
            elif command >= 8:
                todo.append(m.nibble(("short", place), best - 2, 6))
            m.last.insert(0, m.last.pop(how))
        m.state = (11 if s <= 8 else 13) if command <= 6 else 12 if s > 8 else 9 if command == 7 else 10
        kinds.add((command, best))
        pos += best
    ops += [((slot + i) & 7, *x) for i, x in enumerate(todo)]
    state, words = [1 << 32 | w for w in struct.unpack_from("<8I", b, end)], []

    def back(i, kind, x, y):
        s = state[i]
        room = 1 << (64 - y) if kind == "bits" else y << 50
        if s >= room:
            words.append(s & 0xffffffff)
            s >>= 32
        state[i] = s << y | x if kind == "bits" else (s // y << 14) + s % y + x

    for op in reversed(ops):
        back(*op)
    for i in range(7, 0, -1):
        high = state[i] >> 32
        if not high:
            state[i] = state[i] << 32 | words.pop() if words else 1 / 0
            high = state[i] >> 32
        n = high.bit_length() - 1
        if n:
            back(0, "bits", high - (1 << n), n)
        back(0, "bits", n, 5)
        back(0, "bits", state[i] & 0xffffffff, 32)
    if not state[0] >> 32:
        state[0] = state[0] << 32 | words.pop()
    return struct.pack("<%dI" % (len(words) + 2), state[0] >> 32, state[0] & 0xffffffff, *reversed(words))


def stream(b, flags=lambda k: 0, stored=()):
    m, out = Model(), struct.pack("<2I", 0xecca002b, 1 << 30)
    for k, at in enumerate(range(0, len(b), BLOCK)):
        size = min(BLOCK, len(b) - at)
        plain = k in stored or size < 2 * TAIL
        p = b[at:at + size] if plain else packed(m, b, at, size)
        if plain:
            m.seen.update((b[q:q + 4], q) for q in range(at, at + size, 64))
        out += struct.pack("<I", len(p) << 12 | flags(k) | plain) + p
    return out + bytes(4)


def filtered(b, phase):
    """What the packer does to bl, adrp, call and jmp: arm64's first."""
    b = bytearray(b)
    for at in range(phase, len(b) - 3, 4):
        w, = struct.unpack_from("<I", b, at)
        if w >> 26 == 0x25 and w >> 23 & 7 in (0, 7):
            t = (w + (at >> 2)) & 0xffffff
            w = 0x94000000 | (3 << 24 if t >> 23 else 0) | t
        elif w & 0x9f000000 == 0x90000000 and w >> 22 & 3 in (0, 3):
            t = (((w >> 5 & 0x3ffff) << 2 | w >> 29 & 3) + (at >> 12)) & 0xfffff
            w = w & 0x9000001f | t >> 18 << 29 | (t & 0x3ffff | (t >> 17 & 1) << 18) << 5
        struct.pack_into("<I", b, at, w)
    at = 0
    while at + 5 <= len(b):
        if b[at] & 0xfe != 0xe8:
            at += 1
        elif b[at + 4] not in (0, 255):
            at += 4
        else:
            t = (struct.unpack_from("<I", b, at + 1)[0] + at + 1) & 0x1ffffff
            b[at + 1:at + 5] = (t & 0xffffff).to_bytes(3, "big") + (b"\xff" if t >> 24 else b"\0")
            at += 5
    return bytes(b)


def check(what, right):
    print("%s: %s" % ("PASS" if right else "FAIL", what), flush=True)
    if not right:
        sys.exit(1)


FUZZ = r"""
#include "lzraven.c"
#include <stdio.h>
#include <stdlib.h>
int main(int n, char **v) {
    long whole = 0, runs = atol(v[1]);
    unsigned r = 1;
    for (int k = 2; k < n; k++) {
        FILE *f = fopen(v[k], "rb");
        fseek(f, 0, SEEK_END);
        size_t size = ftell(f);
        rewind(f);
        uint8_t *good = malloc(size);
        if (fread(good, 1, size, f) != size) return 1;
        fclose(f);
        for (long i = 0; i < runs; i++) {
            size_t cut = i % 3 ? size : (r = r * 1664525u + 1013904223u) % size, room = i % 5 ? 700000 : r % 700000;
            uint8_t *b = malloc(cut + 1), *out = malloc(room + 1);
            memcpy(b, good, cut);
            for (int j = 0; j < 1 + i % 4 && cut; j++) b[(r = r * 1664525u + 1013904223u) % (i % 2 && cut > 200 ? 200 : cut)] ^= 1u << (r >> 28 & 7);
            b = realloc(b, cut ? cut : 1);
            whole += lzraven(out, room, b, cut) >= 0;
            free(b);
            free(out);
        }
        free(good);
    }
    printf("%ld still unpacked\n", whole);
}
"""

kinds = set()
here = os.path.dirname(os.path.abspath(__file__))
with tempfile.TemporaryDirectory() as d:
    subprocess.run(["cc", "-O3", "-Wall", "-Wextra", "-Werror", "-shared", "-fPIC", "-o", d + "/l.so", here + "/lzraven.c"], check=True)
    f = ctypes.CDLL(d + "/l.so").lzraven
    f.restype, f.argtypes = ctypes.c_long, [ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p, ctypes.c_size_t]

    def unpacked(p, room):
        out = ctypes.create_string_buffer(room + 1)
        n = f(out, room, p, len(p))
        return out.raw[:n] if n >= 0 else n

    text = b"".join(rnd.choice((b"library ", b"cache ", b"macOS ", b"%d, " % rnd.randrange(9999), rnd.randbytes(3), b"a" * rnd.randrange(1, 700))) for _ in range(9000))
    runs = bytearray()
    while len(runs) < 300000:
        far = rnd.choice((1, 2, 5, 17, 300, 5000, 70000, 260000))
        if len(runs) > far and rnd.random() < .8:
            for _ in range(rnd.randrange(1, 40)):
                runs.append(runs[-far])
        else:
            runs += rnd.randbytes(rnd.randrange(1, 9))
    samples = {"text": text[:BLOCK], "matches near and far": bytes(runs), "noise": rnd.randbytes(70000), "one byte": b"x" * 100000, "the smallest coded block": text[:64], "less than that": text[:63], "nothing": b"",
               "a whole block": (text * 2)[:BLOCK], "more than one, the model goes on": (bytes(runs) + text)[:BLOCK + 40000], "a last block of 65 bytes": (text * 2)[:BLOCK + 65]}
    for what, b in samples.items():
        p = stream(b)
        check("%s: %d bytes from %d" % (what, len(b), len(p)), unpacked(p, len(b)) == b)
    b = rnd.randbytes(5 * BLOCK)
    b += b"".join(b[q:q + 200] for q in (64 * rnd.randrange(len(b) // 64 - 4) for _ in range(800)))
    check("matches 2.5 MB back, in blocks that weren't packed", unpacked(stream(b, stored=range(5)), len(b)) == b)
    check("commands %s, %d lengths" % (sorted({c for c, _ in kinds}), len(kinds)), {c for c, _ in kinds} >= set(range(16)) - {5, 6} and any(n == 332 for c, n in kinds if c < 7) and any(n == 348 for c, n in kinds if c > 11))
    b = (text * 2)[:BLOCK] + rnd.randbytes(1000)
    check("a stored block before a coded one, and after", unpacked(stream(b, stored=[0]), len(b)) == b == unpacked(stream(b, stored=[1]), len(b)))

    code = bytearray()
    while len(code) < BLOCK + 60000:
        code += rnd.choice((lambda: struct.pack("<I", 0x94000000 | rnd.randrange(-1 << 23, 1 << 23) & 0x3ffffff), lambda: struct.pack("<I", 0x90000000 | rnd.getrandbits(5) | rnd.getrandbits(2) << 29 | (rnd.randrange(-1 << 17, 1 << 17) & 0x7ffff) << 5),
                            lambda: rnd.randbytes(4), lambda: bytes((0xe8, *rnd.randbytes(3), rnd.choice((0, 255)))) + rnd.randbytes(3)))()
    for phase in (0, 2):
        both = b"".join(filtered(bytes(at) + bytes(code[at:at + BLOCK]), phase)[at:] for at in (0, BLOCK))
        out = unpacked(stream(both, flags=lambda k: 6 | phase << 10), len(code))
        check("both filters, words from byte %d on" % phase, both != code and out == bytes(code))

    p = stream(samples["text"])
    check("too little room is said", unpacked(p, len(samples["text"]) - 1) == -3)
    check("a cut stream too", unpacked(p[:-4], BLOCK) == -2 and unpacked(p[:900], BLOCK) == -2 and unpacked(b"", 0) == -2)
    check("and something else", unpacked(b"x" * 40, BLOCK) == -1)
    names = []
    for i, n in enumerate(("text", "matches near and far", "noise", "the smallest coded block", "more than one, the model goes on")):
        names.append("%s/%d" % (d, i))
        with open(names[-1], "wb") as o:
            o.write(stream(samples[n][-BLOCK // 8:] if len(samples[n]) < BLOCK else samples[n], flags=lambda k: 6))
    with open(d + "/fuzz.c", "w") as o:
        o.write(FUZZ)
    subprocess.run(["cc", "-O1", "-g", "-fsanitize=address,undefined", "-fno-sanitize-recover", "-I", here, "-o", d + "/fuzz", d + "/fuzz.c"], check=True)
    r = subprocess.run([d + "/fuzz", "400", *names], capture_output=True, text=True)
    print(r.stdout + r.stderr[-3000:], end="")
    check("2000 broken streams write nothing outside their room", r.returncode == 0)
