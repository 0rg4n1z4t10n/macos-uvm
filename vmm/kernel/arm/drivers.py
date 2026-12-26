#!/usr/bin/env python3
"""drivers.py KERNEL|- LIST: writes the kernel collection's list of drivers to LIST (with -, it is there already) and says which drivers fill it, by names and sizes only."""
import collections
import re
import sys

from kernel_facts import segments


def dicts(text, start):
    """The keys and spans of the values in the dictionary whose tag ends at START."""
    p, key, out = start, None, []
    tag = re.compile(rb"<(/?)([a-z]+)([^>]*?)(/?)>")
    while True:
        m = tag.search(text, p)
        if m[1]:
            return out, m.end()
        name, q = m[2], m.end()
        if not m[4]:
            if name in (b"dict", b"array", b"set"):
                depth = 1
                while depth:
                    n = tag.search(text, q)
                    if n[2] in (b"dict", b"array", b"set") and not n[4]:
                        depth += -1 if n[1] else 1
                    q = n.end()
            else:
                q = text.index(b"</" + name, q)
                q = text.index(b">", q) + 1
        if name == b"key":
            key = text[m.end():text.rindex(b"</", 0, q)].decode()
        else:
            out.append((key, m.start(), m.end(), q))
        p = q


def text_of(text, item):
    return re.sub(rb"<[^>]*>", b"", text[item[1]:item[3]]).decode("utf-8", "replace") if item else "?"


def main():
    if sys.argv[1] == "-":
        text = open(sys.argv[2], "rb").read()
    else:
        k = open(sys.argv[1], "rb").read()
        info = [s for s in segments(k, 0) if s[0] == "__PRELINK_INFO"][0]
        text = k[info[3]:info[3] + info[4]].rstrip(b"\0")
        open(sys.argv[2], "wb").write(text)
    top, _ = dicts(text, re.search(rb"<dict[^>]*>", text).end())
    print("the list has", ", ".join("%s %d" % (n, d - b) for n, b, c, d in top))
    array = [t for t in top if t[0] == "_PrelinkInfoDictionary"][0]
    by_driver, by_class, by_key, count, p = collections.Counter(), collections.Counter(), collections.Counter(), collections.Counter(), text.index(b"<dict", array[2])
    while text[p:p + 5] == b"<dict":
        got, end = dicts(text, text.index(b">", p) + 1)
        d = {n: (n, a, b, c) for n, a, b, c in got}
        name = text_of(text, d.get("CFBundleIdentifier"))
        by_driver[name] += end - p
        for n, a, b, c in got:
            by_key[n] += c - a
        for n in ("IOKitPersonalities", "IOKitPersonalities_arm64e", "IOKitPersonalities_arm64"):
            if n in d and text[d[n][1]:d[n][1] + 5] == b"<dict" and text[d[n][2] - 2:d[n][2]] != b"/>":
                for _, a, b, c in dicts(text, d[n][2])[0]:
                    inner = {x[0]: x for x in dicts(text, b)[0]}
                    provider = text_of(text, inner.get("IOProviderClass"))
                    by_class[provider] += c - a
                    count[provider] += 1
        p = end
        while text[p:p + 1] in b" \t\n" and p < array[3]:
            p += 1
    print(len(by_driver), "drivers; largest:", ", ".join("%s %d" % x for x in by_driver.most_common(40)))
    print("by key:", ", ".join("%s %d" % x for x in by_key.most_common(25)))
    print("by what they wait for (bytes, descriptions):", ", ".join("%s %d %d" % (n, b, count[n]) for n, b in by_class.most_common(90)))
    print("all drivers:", " ".join(sorted(by_driver)))


if __name__ == "__main__":
    main()
