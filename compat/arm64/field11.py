#!/usr/bin/env python3
"""field11.py BUILD KEXT-EXECUTABLE CODE...: for each trace code (hex) that a driver writes: the function, and which field each of the note's values comes from, as far as a look back over the instructions before it shows. Offsets only."""
import struct, sys
wanted, sys.argv = sys.argv[2:], sys.argv[:2]
import near11, bisect
d = near11.Driver(wanted[0])
lo, off, size, _ = next(s for s in d.segments if s[3] == "__TEXT_EXEC")
words = struct.unpack("<%dI" % (size // 4), d.b[off:off + size // 4 * 4])
for want in (int(x, 16) for x in wanted[1:]):
    for i, w in enumerate(words):
        if w & 0xFFE00000 == 0x72A00000 and w >> 5 & 0xFFFF == want >> 16 or w & 0xFFE00000 == 0x52A00000 and w >> 5 & 0xFFFF == want >> 16:
            low = next((words[j] >> 5 & 0xFFFF for j in [*range(i - 1, max(i - 9, 0), -1), *range(i + 1, i + 4)] if words[j] & 0xFF80001F in (0x52800000 | w & 31, 0x72800000 | w & 31)), 0)
            if low & ~3 != want & 0xFFFC:
                continue
            va = lo + 4 * i
            at = d.places[bisect.bisect_right(d.places, va) - 1]
            seen = {}
            for q in range(max(at, va - 40 * 4), va + 10 * 4, 4):
                x = d.code(q)
                if not x:
                    continue
                r = x.op_str.replace("[", "").replace("]", "").replace("!", "").split(", ")
                if x.mnemonic[:3] == "ldr":
                    seen["x" + r[0][1:]] = "%s+%s" % (r[1], r[2] if len(r) > 2 else 0)
                elif x.mnemonic == "ldp":
                    seen["x" + r[0][1:]] = seen["x" + r[1][1:]] = "%s+%s pair" % (r[2], r[3] if len(r) > 3 else 0)
                elif x.mnemonic in ("mov", "and", "ubfx", "orr", "add", "lsl") and r[0][0] in "xw":
                    seen["x" + r[0][1:]] = x.mnemonic + " " + ",".join(seen.get("x" + y[1:], y) if y[0] in "xw" else y for y in r[1:])
            print("%#x" % want, d.names[at], "+%#x" % (va - at), {k: seen[k] for k in ("x1", "x2", "x3", "x4") if k in seen})
