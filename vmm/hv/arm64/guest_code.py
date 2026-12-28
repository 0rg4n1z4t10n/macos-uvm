#!/usr/bin/env python3
"""guest_code.py CLANG OUT.s FILE.c...: assembles the x86 code that these files hold for the guest, where the host's processor isn't Intel's.

It comes out as bytes under the same names. The blocks are those between "#ifdef __x86_64__" and __asm__( ... );
"""
import re
import subprocess
import sys
import tempfile

clang, out, *files = sys.argv[1:]
text = ""
for name in files:
    for block in re.findall(r"^#ifdef __x86_64__[^\n]*\n__asm__\(\n(.*?)^\);\n", open(name).read(), re.S | re.M):
        text += "".join(s.encode().decode("unicode_escape") for s in re.findall(r'^"((?:[^"\\]|\\.)*)"', block, re.M))
with tempfile.TemporaryDirectory() as d:
    open(f"{d}/code.s", "w").write(text)
    subprocess.run([clang, "-target", "x86_64-unknown-none-elf", "-c", f"{d}/code.s", "-o", f"{d}/code.o"], check=True)
    elf = open(f"{d}/code.o", "rb").read()


def word(at, size):
    return int.from_bytes(elf[at : at + size], "little")


table, size, count = word(0x28, 8), word(0x3A, 2), word(0x3C, 2)
sections = [table + i * size for i in range(count)]
kind = lambda s: word(s + 4, 4)
names = next(s for s in sections if kind(s) == 2)
strings = word(sections[word(names + 0x28, 4)] + 0x18, 8)
section_names = word(sections[word(0x3E, 2)] + 0x18, 8)
cstring = lambda at: elf[at : elf.index(b"\0", at)].decode()
data = next(i for i, s in enumerate(sections) if cstring(section_names + word(s, 4)) == ".data")
assert not any(kind(s) in (4, 9) for s in sections), "the guest's code has relocations"
labels = {}
for at in range(word(names + 0x18, 8), word(names + 0x18, 8) + word(names + 0x20, 8), 24):
    if word(at + 6, 2) == data and elf[at + 4] >> 4 == 1:
        labels.setdefault(word(at + 8, 8), []).append(cstring(strings + word(at, 4)))
start, length = word(sections[data] + 0x18, 8), word(sections[data] + 0x20, 8)
with open(out, "w") as f:
    f.write(".data\n")
    for i in range(length + 1):
        for label in labels.get(i, []):
            f.write(f".globl {label}\n{label}:\n")
        if i < length:
            f.write(f".byte {elf[start + i]}\n")
