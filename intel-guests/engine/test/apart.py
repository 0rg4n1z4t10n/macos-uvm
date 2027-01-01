#!/usr/bin/env python3
"""apart.py FUNCTIONS SEED PROGRAMS: x86-64 code that reads, writes, calls and jumps relative to where it lies, for apart.c. All of it gives the same at any address."""
import random
import sys

count, seed, programs = (int(a) for a in sys.argv[1:4])
draw = random.Random(seed)
regs = ["%rax", "%rcx", "%rdx", "%rsi", "%r8", "%r9", "%r10", "%r11"]
out, later = [], []
spot = calls = 0
which = ""


def label():
    global spot
    spot += 1
    return f"Ls{which}{spot}"


def step(n, depth=0):
    global calls
    a, b = draw.sample(regs, 2)
    kind = draw.randrange(13)
    if kind == 0:
        return [f"addq Lc{which}{draw.randrange(count)}(%rip), {a}"]
    if kind == 1:
        return [f"leaq Lc{which}{draw.randrange(count)}(%rip), {a}", f"leaq f{which}{draw.randrange(count)}(%rip), {b}", f"subq {b}, {a}", f"movq $7, {b}"]
    if kind in (2, 3) and n + 1 < count and not depth and not calls:
        calls += 1
        other = min(count - 1, n + 1 + int(draw.expovariate(0.15)))
        call = [f"call f{which}{other}"] if kind == 2 else [f"leaq f{which}{other}(%rip), %rdi", "call *%rdi"]
        return ["pushq %rsi"] + call + ["popq %rsi"]
    if kind == 4:
        here = label()
        return [f"call {here}", f"{here}: popq {a}", f"leaq {here}(%rip), {b}", f"subq {b}, {a}", f"movq $7, {b}"]
    if kind == 5:
        away, back = label(), label()
        later.append([f"{away}: rolq ${draw.randrange(1, 63)}, {a}", f"xorq Lc{which}{draw.randrange(count)}(%rip), {b}", f"jmp {back}"])
        return [f"cmpq {a}, {b}", f"j{draw.choice(['b', 'ae', 'e', 'ne', 'l', 'g', 's', 'o', 'p'])} {away}", f"{back}:"]
    if kind == 6:
        return [f"addq {a}, _written{which}+{8 * draw.randrange(1000)}(%rip)"]
    if kind == 7:
        return [f"xorq _written{which}+{8 * draw.randrange(1000)}(%rip), {a}"]
    if kind == 8 and depth < 1:
        top = label()
        return [f"movl ${draw.randrange(2, 9)}, %ebx", f"{top}:"] + sum((step(n, 1) for _ in range(2) if draw.random() < .5), []) + [f"addq %rbx, {a}", "decl %ebx", f"jnz {top}"]
    if kind == 9:
        return [f"movq Lc{which}{draw.randrange(count)}(%rip), %xmm1", f"movq {a}, %xmm0", "paddq %xmm1, %xmm0", f"movq %xmm0, {a}"]
    if kind == 10:
        return [f"leaq Lc{which}{draw.randrange(count)}(%rip), {b}", f"leaq f{which}{n}(%rip), {a}", f"subl {a.replace('r', 'e', 1) if a[2] not in '89' and '1' not in a else a + 'd'}, {b.replace('r', 'e', 1) if b[2] not in '89' and '1' not in b else b + 'd'}", f"movq $7, {a}"]
    return [draw.choice([f"addq {a}, {b}", f"xorq {a}, {b}", f"rolq ${draw.randrange(1, 63)}, {a}", f"imulq ${draw.randrange(3, 99999) | 1}, {a}, {b}", f"subq {a}, {b}"])]


for which in "abcdefgh"[:programs]:
    out.append(f".text\n.p2align 12\n.globl _blob{which}\n_blob{which}:")
    # A header like any program's or library's, which says how long it is.
    out += [".long 0xfeedfacf, 0x01000007, 3, 6, 1, 72, 0, 0, 0x19, 72, 0, 0, 0, 0", f".quad 0, _written{which} + 8192 - _blob{which}, 0, _written{which} - _blob{which}, 0, 0"]
    for n in range(count):
        calls = 0
        out.append(f"Lc{which}{n}: .quad {draw.getrandbits(64):#x}")
        if draw.random() < .3:
            out.append(f".skip {draw.randrange(1, 900)}, 0x90")
        out.append(f"f{which}{n}: pushq %rbx")
        for _ in range(draw.randrange(3, 14)):
            out += step(n)
        out += ["popq %rbx", "ret"]
        while later and draw.random() < .7:
            out += later.pop(0)
    for lines in later:
        out += lines
    later = []
    out += [".p2align 12", f".globl _written{which}", f"_written{which}: .skip 8192", ".p2align 12", f".globl _entries{which}", f"_entries{which}:"] + [f".long f{which}{n} - _blob{which}" for n in range(count)]

print("\n".join(out))
