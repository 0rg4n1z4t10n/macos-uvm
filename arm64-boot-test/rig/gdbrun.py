"""Start a loaded kernel under QEMU's emulation without changing it.

QEMU's debugger stops the guest at the calls that only Apple's hypervisor answers and at registers that only Apple's
processors have, and this script steps over them.
"""
import os, re, socket, subprocess, sys, time

work, seconds, cpu = sys.argv[1], float(sys.argv[2]), sys.argv[3]
qemu_extra = sys.argv[4:]
layout = {"site": [], "impdef": {}, "kext": []}
for line in open(f"{work}/layout.txt"):
    k, *v = line.split()
    if k == "site": layout["site"].append(int(v[0], 16))
    elif k == "impdef": layout["impdef"][int(v[0], 16)] = int(v[1], 16)
    elif k == "kext": layout["kext"].append((int(v[0], 16), int(v[1], 16), v[2]))
    else: layout[k] = int(v[0], 16)
to_pa = layout["kc_pa"] - layout["kc_va"]


def where(pc):
    va = pc if pc >> 60 else pc - to_pa
    for lo, hi, name in layout["kext"]:
        if lo <= va < hi: return f"{name}+{va - lo:#x}"
    return "?"


serial = f"{work}/serial.txt"
for f in (serial, f"{work}/qemu.txt"):
    if os.path.exists(f): os.remove(f)
sock = f"{work}/gdb.sock"
if os.path.exists(sock): os.remove(sock)
q = subprocess.Popen([
    "qemu-system-aarch64", "-M", "virt,gic-version=3", "-cpu", cpu, "-m", "4G", "-smp", "1", "-display", "none",
    "-monitor", "none", "-serial", f"file:{serial}", "-S", "-gdb", f"unix:{sock},server=on,wait=off",
    "-d", "unimp,guest_errors", "-D", f"{work}/qemu.txt",
    "-device", f"loader,file={work}/ram.bin,addr={layout['load']:#x},force-raw=on",
    "-device", f"loader,addr={layout['load']:#x},cpu-num=0", *qemu_extra])
for _ in range(200):
    try:
        s = socket.socket(socket.AF_UNIX); s.connect(sock); break
    except OSError:
        time.sleep(0.1)
        if q.poll() is not None: sys.exit(f"QEMU ended with {q.returncode}")
buf = b""


def recv(timeout=None):
    global buf
    end = None if timeout is None else time.time() + timeout
    while True:
        m = re.search(rb"\$([^#]*)#..", buf)
        if m:
            buf = buf[m.end():]
            s.sendall(b"+")
            return m.group(1).decode("latin1")
        s.settimeout(None if end is None else max(0.01, end - time.time()))
        try: d = s.recv(65536)
        except (TimeoutError, socket.timeout): return None
        if not d: sys.exit("QEMU closed the debugger")
        buf += d


def cmd(c):
    s.sendall(f"${c}#{sum(c.encode()) & 255:02x}".encode())
    return recv()


def reg(n): return int.from_bytes(bytes.fromhex(cmd(f"p{n:x}")), "little")
def setreg(n, v): cmd(f"P{n:x}={v.to_bytes(8, 'little').hex()}")


cmd("qSupported")
actions = {}
for va in layout["site"]: actions[va] = ("call", None)
for va, w in layout["impdef"].items(): actions[va] = ("reg", w)
for va in list(actions): actions[va + to_pa] = actions[va]
for a in actions:
    r = cmd(f"Z0,{a:x},4")
    if r != "OK": print("breakpoint refused", hex(a), r)
hits, first = {}, set()
start = time.time()
print(f"started, {len(actions)} stops set", flush=True)
state = "time limit"
while time.time() - start < seconds:
    s.sendall(b"$c#63")
    r = recv(seconds - (time.time() - start))
    if r is None: break
    if r[0] not in "ST": state = f"debugger said {r}"; break
    pc = reg(32)
    kind = actions.get(pc)
    if not kind: state = f"unexpected stop {r} at {pc:#x} {where(pc)}"; break
    hits[pc] = hits.get(pc, 0) + 1
    if kind[0] == "call":
        setreg(0, 0); setreg(32, pc + 8)
    else:
        w = kind[1]
        name = f"s{2 + (w >> 19 & 1)}_{w >> 16 & 7}_c{w >> 12 & 15}_c{w >> 8 & 15}_{w >> 5 & 7}"
        if pc not in first and len(first) < 60:
            first.add(pc)
            print(f"{time.time() - start:7.2f} {'read ' if w >> 21 & 1 else 'write'} {name} at {where(pc)}", flush=True)
        if w >> 21 & 1 and w & 31 != 31: setreg(w & 31, 0)
        setreg(32, pc + 4)
s.sendall(b"\x03"); recv(5)
pc = reg(32)
print(f"ended after {time.time() - start:.1f} s: {state}; pc {pc:#x} {where(pc)} cpsr {int.from_bytes(bytes.fromhex(cmd('p21')), 'little'):#x}")
print("registers", " ".join(f"x{i}={reg(i):x}" for i in range(31)), f"sp={reg(31):x}")
for a, n in sorted(hits.items(), key=lambda x: -x[1])[:25]: print(f"  {n:7} {actions[a][0]} {where(a)}")
q.kill()
print("--- console")
t = open(serial, errors="replace").read()
print(t if len(t) < 60000 else t[:30000] + "\n[...]\n" + t[-30000:])
print("--- QEMU notes")
os.system(f"sort {work}/qemu.txt | uniq -c | sort -rn | head -40")
