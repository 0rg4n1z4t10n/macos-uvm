#!/usr/bin/env python3
"""Counts the config-space accesses IOPCIFamily-681.140.3 makes at boot for a flat bus 0 (x86, no hot plug).
A walk through the source, not a run of it: each add() names the lines it follows (C = IOPCIConfigurator.cpp,
B = IOPCIBridge.cpp, D = IOPCIDevice.cpp, M = IOPCIMessagedInterruptController.cpp)."""
import collections, sys

class Dev:
    def __init__(s, name, caps=(), bars=0, cls='dev', driver=True):
        s.name, s.caps, s.bars, s.cls, s.driver = name, list(caps), bars, cls, driver
        s.r = collections.Counter(); s.w = collections.Counter(); s.regs = collections.Counter()
    def rd(s, step, reg, n=1): s.r[step] += n; s.regs[reg & ~3] += n
    def wr(s, step, n=1): s.w[step] += n

def walk(d, step, cap):                             # C:2538-2604
    if cap == 'ext':                                # C:2555-2557: status, then a walk for PCI Express
        d.rd(step, 4)
        if not d.caps: return False
        if walk(d, step, 'pcie'): d.rd(step, 0x100) # C:2563, our VMM answers 0 there
        return False
    d.rd(step, 4)
    if not d.caps: return False
    d.rd(step, 0x34)
    for i, c in enumerate(d.caps):
        d.rd(step, 0x40 + 16 * i)
        if c == cap: return True
    return False

def device(d):
    s = '1 scan'
    d.rd(s, 0); d.rd(s, 0xc); d.rd(s, 8)            # C:2230, 2308, 2309
    if walk(d, s, 'pcie'): d.rd(s, 0x4c); d.rd(s, 0x44); d.rd(s, 0x64)   # C:2354, 2431, 2432
    d.rd(s, 0xc)                                    # C:1909
    if d.cls != 'host':                             # C:2514
        s = '2 BAR sizing'
        d.rd(s, 4); d.wr(s, 2)                      # C:2699, 4085-4096
        for reg in (0x30, 0x10, 0x14, 0x18, 0x1c, 0x20, 0x24): d.rd(s, reg, 2); d.wr(s, 2)  # C:2708-2711, 2731-2734
    s = '3 allocation'
    for _ in range(4): d.rd(s, 0xc, 2); d.wr(s)     # C:4130, 4529-4531; bus numbers (C:3133), then memory and I/O (C:3205), twice each (C:3882, 4073)
    if d.bars: d.rd(s, 4); d.wr(s, 2 + d.bars)      # C:4166-4205: written back even when nothing moved
    s = '4 properties'
    d.rd(s, 0); d.rd(s, 8); d.rd(s, 0x2c)           # C:874, 892, 922
    s = '5 capabilities'
    d.rd(s, 0xc); walk(d, s, 'pm')                  # B:3408, 3414
    msi = walk(d, s, 'msi')                         # B:3423
    if not msi or d.cls == 'net': walk(d, s, 'msix')# B:3425-3427
    walk(d, s, 'ext'); walk(d, s, 'ext')            # B:3435, 3439
    pcie = walk(d, s, 'pcie')                       # B:3447
    if pcie: d.rd(s, 0x40)                          # B:3450
    walk(d, s, 'ext')                               # B:3494
    if pcie: d.rd(s, 0x44); d.rd(s, 0x4c); d.rd(s, 0x50); d.rd(s, 0)     # B:3517, 3518, 3525, 3551
    walk(d, s, 'ext'); walk(d, s, 'fpb'); walk(d, s, 'ext'); walk(d, s, 'ext')  # B:3608, 3660, 3666, 3672
    s = '6 register copy'
    for i in range(16): d.rd(s, 4 * i)              # B:3003-3006
    if pcie: d.rd(s, 0x40); d.rd(s, 0x50); d.rd(s, 0x4c)                 # B:2782-2786
    if d.driver and msi:
        s = '7 interrupt'
        d.rd(s, 0x3c); d.wr(s)                      # B:5758, 5779
        d.rd(s, 0x40); d.wr(s, 4)                   # M:414, 642-655 (64-bit address form)
        d.wr(s, 2); d.rd(s, 4)                      # M:679-683

HOST = lambda: Dev('host bridge', ['pcie'], cls='host', driver=False)
LPC = lambda: Dev('lpc', driver=False)
sets = {
  'profiled VM (7: host, 3 AHCI, net, vsock, lpc)': [HOST(), Dev('ahci', ['msi'], 1), Dev('ahci', ['msi'], 1), Dev('ahci', ['msi'], 1),
        Dev('net', ['msix', 'msi'], 2, 'net'), Dev('vsock', ['msi'], 1, 'net'), LPC()],
  'direct boot (host, blk, vsock, lpc)': [HOST(), Dev('blk', ['msi'], 1), Dev('vsock', ['msi'], 1, 'net'), LPC()],
  'direct boot + net': [HOST(), Dev('blk', ['msi'], 1), Dev('net', ['msi'], 1, 'net'), Dev('vsock', ['msi'], 1, 'net'), LPC()],
  'only blk + vsock': [Dev('blk', ['msi'], 1), Dev('vsock', ['msi'], 1, 'net')],
}
for name, devs in sets.items():
    for d in devs: device(d)
    absent = 32 - len(devs)
    r = sum(sum(d.r.values()) for d in devs) + absent; w = sum(sum(d.w.values()) for d in devs)
    print(f'{name}: {r} reads + {w} writes = {r + w} ({absent} of the reads find an empty slot)')
    for d in devs: print(f'   {d.name:12} {sum(d.r.values()):4} r {sum(d.w.values()):3} w   status register read {d.regs[4]:2} times')
    steps = sorted({k for d in devs for k in [*d.r, *d.w]})
    print('   by step:', ', '.join(f"{k[2:]} {sum(d.r[k] + d.w[k] for d in devs)}" for k in steps))
