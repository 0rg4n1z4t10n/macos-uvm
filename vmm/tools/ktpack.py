#!/usr/bin/env python3
"""The kernel's trace from `ktrace -b` (vmm/guest/ktrace.c), made small: ktpack.py RAW OUT.xz. load(OUT.xz) gives it back as a dict:
tsc and now (one moment on both clocks), names (thread: name) and events, a list of (time in ns of uptime, thread, cpu, debugid, arg1..arg4)."""
import array, lzma, struct, sys

HEADER = "<8sIIQQQQ"


def pack(raw, out):
    data = open(raw, "rb").read()
    n_names, n_events = struct.unpack_from("<QQ", data, 32)
    start = struct.calcsize(HEADER) + 32 * n_names
    words = array.array("Q", data[start:start + 64 * n_events])
    times = words[0::8]
    steps = array.array("q", [times[0]] + [b - a for a, b in zip(times, times[1:])]) if times else array.array("q")
    with lzma.open(out, "wb", preset=6) as f:
        f.write(data[:start])
        f.write(steps.tobytes())
        for column in range(1, 7):
            f.write(words[column::8].tobytes())


def load(path):
    data = lzma.open(path).read()
    magic, numer, denom, tsc, now, n_names, n = struct.unpack_from(HEADER, data)
    at = struct.calcsize(HEADER)
    names = {}
    for i in range(n_names):
        thread, _, name = struct.unpack_from("<Qi20s", data, at + 32 * i)
        names[thread] = name.split(b"\0")[0].decode(errors="replace")
    at += 32 * n_names
    columns = []
    for i in range(7):
        columns.append(array.array("q" if i == 0 else "Q", data[at:at + 8 * n]))
        at += 8 * n
    events, t = [], 0
    for step, a1, a2, a3, a4, thread, last in zip(*columns):
        t += step
        events.append((t * numer // denom, thread, last >> 32, last & 0xffffffff, a1, a2, a3, a4))
    return {"tsc": tsc, "now": now * numer // denom, "names": names, "events": events}


if __name__ == "__main__":
    pack(sys.argv[1], sys.argv[2])
