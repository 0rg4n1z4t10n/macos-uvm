"""Start a loaded kernel under QEMU's emulation and say how far it gets.

QEMU's debugger stops the guest at registers that only Apple's processors have, and this script steps over them. It also
notes where the kernel starts to wait.
usage: gdbrun.py DIR SECONDS [QEMU options]
"""
import bisect, collections, ctypes, json, mmap, os, re, socket, subprocess, sys, tempfile, threading, time

work, seconds, extra = sys.argv[1], float(sys.argv[2]), sys.argv[3:]
WAITS = ["IOSleep", "IOLockSleep", "IOLockSleepDeadline", "IORecursiveLockSleep", "IORecursiveLockSleepDeadline",
         "thread_block", "thread_block_parameter", "msleep", "tsleep", "semaphore_wait"]
MATCHES = ["IOService22waitForMatchingService", "IOService14waitForService"]
TEXTS = ["panic", "IOLog", "kprintf"]
# Lookups by name: the function, which argument holds the name, and what a miss returns.
LOOKUPS = {"SecureDTGetProperty": (1, 0xffffffff), "DTGetProperty": (1, 0xffffffff), "SecureDTLookupEntry": (1, 0xffffffff),
           "DTLookupEntry": (1, 0xffffffff), "PE_parse_boot_argn": None, "PE_get_default": (0, 0),
           "_ZNK15IORegistryEntry11getPropertyEPKc": (1, 0), "_ZNK15IORegistryEntry12copyPropertyEPKc": (1, 0),
           "_ZNK15IORegistryEntry11getPropertyEPKcPK15IORegistryPlanej": (1, 0),
           "_ZNK15IORegistryEntry12copyPropertyEPKcPK15IORegistryPlanej": (1, 0),
           "_ZN15IORegistryEntry8fromPathEPKcPK15IORegistryPlanePcPiPS_": (0, 0)}
lay, impdef, kexts, disks, memdisk = {}, {}, [], [], None
for line in open(f"{work}/layout.txt"):
    k, *v = line.split()
    if k == "impdef": impdef[int(v[0], 16)] = int(v[1], 16)
    elif k == "kext": kexts.append((int(v[0], 16), int(v[1], 16), v[2]))
    elif k == "memdisk": memdisk = (int(v[0], 16), int(v[1], 16), " ".join(v[2:]))
    elif k == "disk": disks.append(line.split(None, 1)[1].strip())
    elif k != "site": lay[k] = int(v[0], 16)
C = ctypes
AFTER = 400 if lay.get("ecam") else 25
# rig/calls: a function's symbol and what to show of its arguments, one letter each: s text, o an OSString, x a number, d what a pointer
# and a length after it describe, - nothing.
try: CALLS = dict(l.split() for l in open("rig/calls") if l.strip())
except FileNotFoundError: CALLS = {}
syms = sorted((int(a, 16), n[1:]) for a, n in (l.split(None, 1) for l in open(f"{work}/symbols.txt", errors="replace").read().splitlines() if " " in l))
addrs = [a for a, _ in syms]
to_pa = lay["kc_pa"] - lay["kc_va"]


def where(pc):
    va = pc | 0xffff800000000000 if pc >> 40 else pc - to_pa
    for lo, hi, name in kexts:
        if lo <= va < hi:
            i = bisect.bisect_right(addrs, va) - 1
            near = f" ~{syms[i][1]}+{va - addrs[i]:#x}" if i >= 0 and addrs[i] >= lo else ""
            return f"{name.replace('com.apple.', '')}+{va - lo:#x}{near}"
    return f"{pc:#x}"


serial, notes, sock, mon = (f"{work}/{n}" for n in ("serial.txt", "qemu.txt", "gdb.sock", "mon.sock"))
for f in (serial, notes, sock, mon):
    if os.path.exists(f): os.remove(f)
RAM, RAM_SIZE = 0x40000000, lay["ram_size"]
with open(f"{work}/ram.img", "w+b") as f:
    f.truncate(RAM_SIZE)
    memory = mmap.mmap(f.fileno(), RAM_SIZE)
with open(f"{work}/ram.bin", "rb") as f:
    f.readinto(memoryview(memory)[lay["load"] - RAM:])
os.remove(f"{work}/ram.bin")
if memdisk:
    with open(memdisk[2], "rb") as f:
        f.seek(memdisk[1])
        f.readinto(memoryview(memory)[memdisk[0] - RAM:memdisk[0] - RAM + os.path.getsize(memdisk[2]) - 2 * memdisk[1]])
q = subprocess.Popen([
    "qemu-system-aarch64", "-M", "virt,gic-version=3,memory-backend=ram",
    "-object", f"memory-backend-file,id=ram,size={RAM_SIZE},share=on,mem-path={work}/ram.img", "-cpu", "max,pauth-impdef=on,sve=off,sme=off", "-m", f"{RAM_SIZE >> 20}M", "-smp", str(lay["cpus"]),
    "-display", "none", "-monitor", f"unix:{mon},server=on,wait=off", "-serial", f"file:{serial}", "-S",
    "-gdb", f"unix:{sock},server=on,wait=off", "-d", "unimp,guest_errors", "-D", notes,
    "-global", "gpex-pcihost.allow-unmapped-accesses=off",
    "-device", f"loader,addr={lay['load']:#x},cpu-num=0", *extra])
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
        except TimeoutError: return None
        if not d: sys.exit("QEMU closed the debugger")
        buf += d


def send(c): s.sendall(f"${c}#{sum(c.encode()) & 255:02x}".encode())
def cmd(c): send(c); return recv()


thread = "1"


def stopped(r):
    """Makes the CPU that stopped the one whose registers are read."""
    global thread
    t = re.search(r"thread:([0-9a-f]+)", r)
    if t and t.group(1) != thread: thread = t.group(1); cmd(f"Hg{thread}")


def step(pc):
    """Runs one instruction on this CPU alone, past a breakpoint."""
    if pc: cmd(f"z0,{pc:x},4")
    cmd(f"vCont;s:{thread}")
    if pc: cmd(f"Z0,{pc:x},4")


def sysreg(n): return reg(sysregs[n])
def reg(n): return int.from_bytes(bytes.fromhex(cmd(f"p{n:x}")), "little")
def setreg(n, v): cmd(f"P{n:x}={v.to_bytes(8, 'little').hex()}")


def read64(a):
    r = cmd(f"m{a:x},10")
    return None if len(r) != 32 else [int.from_bytes(bytes.fromhex(r[i:i + 16]), "little") for i in (0, 16)]


def text(a):
    r = cmd(f"m{a:x},a0")
    return bytes.fromhex(r).split(b"\0")[0].decode("latin1") if len(r) % 2 == 0 and r[0] != "E" else "?"


def names_in(a, depth=4):
    """The texts that a dictionary of the kernel leads to."""
    out, at = [], a | 0xffff800000000000
    for i in range(0, 0x50, 16):
        for v in read64(at + i) or ():
            if not (v >> 40) & 0x7f or v & 1 << 55 == 0: continue
            v |= 0xffff800000000000
            t = text(v) if v else ""
            if len(t) > 3 and t.isascii() and t.isprintable(): out.append(t)
            elif depth > 1: out += names_in(v, depth - 1) if depth > 1 and v != at else []
    return list(dict.fromkeys(out))[:12]


def physical_or_virtual(a, n):
    r = cmd(f"m{a:x},{n:x}")
    return b"" if r[:1] == "E" else bytes.fromhex(r)


def formatted():
    """The text of an IOLog-like call: Apple passes the arguments after the format on the stack."""
    fmt, args = text(reg(0)), reg(31)
    def one(m):
        nonlocal args
        if m.group(0) == "%%": return "%"
        v = (read64(args) or [0])[0]
        args += 8
        c = m.group(0)[-1]
        if c == "s": return text(v) if v else "(null)"
        if c == "c": return chr(v & 127)
        if c in "di": return str(v - (1 << 64) if v >> 63 and "l" in m.group(0) else (v & 0xffffffff) - ((v & 0x80000000) << 1) if "l" not in m.group(0) else v)
        return f"{v:#x}"
    return re.sub(r"%[-+ #0-9.*]*(?:hh|h|ll|l|z|j|q)?[a-zA-Z%]", one, fmt).strip()


m = None


def hmp(c):
    """QEMU's monitor, up to its next prompt."""
    global m
    def until():
        out = b""
        while not out.endswith(b"(qemu) "): out += m.recv(65536)
        return out.decode(errors="replace")
    if not m:
        m = socket.socket(socket.AF_UNIX); m.connect(mon); m.settimeout(10); until()
    m.sendall(c.encode() + b"\n")
    return until()


class Access(C.Structure):
    _fields_ = [(n, C.c_bool) for n in ("load", "simd", "writeback", "sign", "wide")] + [
        ("size", C.c_uint), ("count", C.c_uint), ("rt", C.c_uint * 2), ("rn", C.c_uint), ("offset", C.c_int64)]


class Key(C.Structure): _fields_ = [("key", C.c_uint8 * 32), ("len", C.c_uint), ("encrypt", C.c_bool), ("cbc", C.c_bool)]


MEM = C.CFUNCTYPE(C.c_bool, C.c_void_p, C.c_uint64, C.POINTER(C.c_uint8), C.c_uint32, C.c_bool)


class Aes(C.Structure):
    _fields_ = [("irq_status", C.c_uint32), ("irq_enable", C.c_uint32), ("flag_info", C.c_uint32), ("queue", C.c_uint32 * 9),
                ("queued", C.c_uint), ("keys", Key * 2), ("iv", C.c_uint8 * 64), ("commands", C.c_uint64), ("failures", C.c_uint64),
                ("ctx", C.c_void_p), ("mem", MEM)]


def physical(pa, n=0, data=None):
    if RAM <= pa < RAM + RAM_SIZE:
        if data is None: return memory[pa - RAM:pa - RAM + n]
        memory[pa - RAM:pa - RAM + len(data)] = data
        return b""
    cmd("Qqemu.PhyMemMode:1")
    out = b""
    for i in range(0, n or len(data), 1024):
        if data is None: out += bytes.fromhex(cmd(f"m{pa + i:x},{min(1024, n - i):x}"))
        else: cmd(f"M{pa + i:x},{len(data[i:i + 1024]):x}:{data[i:i + 1024].hex()}")
    cmd("Qqemu.PhyMemMode:0")
    return out


@MEM
def aes_mem(_, pa, buf, n, write):
    if write: physical(pa, data=C.string_at(buf, n))
    else: C.memmove(buf, physical(pa, n), n)
    return True


lib = C.CDLL(os.path.join(os.path.dirname(os.path.abspath(work)), "devices.dylib"))
lib.aes_interrupt.restype = lib.decode_access.restype = C.c_bool
lib.aes_read.restype = C.c_uint32
engine, pages, line = Aes(mem=aes_mem), set(), False
intid = lay["aes_irq"] + (32 if lay["aes_irq"] < 32 else 0)


class Pci(C.Structure):
    _fields_ = [(n, C.c_uint64) for n in ("ecam", "ecam_size", "mem", "mem_size", "msi_frame")] + [("spi", C.c_uint32), ("spis", C.c_uint32),
                ("ram", C.CFUNCTYPE(C.c_void_p, C.c_void_p, C.c_uint64, C.c_uint64)), ("interrupt", C.CFUNCTYPE(None, C.c_void_p, C.c_uint32)), ("ctx", C.c_void_p),
                ("line", C.c_void_p), ("line_base", C.c_uint32)]


raised, base_pointer = collections.deque(), C.addressof(C.c_char.from_buffer(memory))


def pci_ram(_, pa, n): return base_pointer + pa - RAM if RAM <= pa and n <= RAM_SIZE and pa - RAM <= RAM_SIZE - n else None
def pci_interrupt(_, i): raised.append(i)


def deliver():
    while raised:
        i = raised.popleft()
        physical(lay["gicd"] + 0xc00 + i // 16 * 4, data=(int.from_bytes(physical(lay["gicd"] + 0xc00 + i // 16 * 4, 4), "little") | 2 << i % 16 * 2).to_bytes(4, "little"))
        physical(lay["gicd"] + 0x200 + i // 32 * 4, data=(1 << i % 32).to_bytes(4, "little"))


def ask():
    """Waits for the agent in the guest, then runs an echo and each line of rig/ask there."""
    if lib.ask_ready(listener, int(seconds * 1000)): return
    answered.set()
    print(f"{time.time() - start:7.2f} AGENT READY", flush=True)
    global deadline, state
    out, lines = C.create_string_buffer(60000), ["echo hello from macOS"]
    asked = next((f for f in (f"rig/ask.{os.path.basename(work)}", f"rig/ask.{os.path.basename(work).split(chr(45))[0]}", "rig/ask") if os.path.exists(f)), "/dev/null")
    lines += [l.strip() for l in open(asked) if l.strip()]
    for l in lines:
        t = time.time()
        deadline = max(deadline, t + 200)
        if l.startswith("resize "):
            lib.gfx_resize(*map(int, l.split()[1:]))
            l = 'echo "size %s %s 1" > /private/tmp/size; (sleep 2; cat /private/tmp/size; sleep 25) | uvm-window 2>&1 | grep -v "^icon\\|^menus\\|^pointer" | cut -c1-160' % tuple(l.split()[1:])
        if l == "not recovery":
            kind = lay.get("variant", 0) and int.from_bytes(memory[lay["variant"]:lay["variant"] + 8], "little")
            if kind: memory[lay["variant"]:lay["variant"] + 8] = (kind & ~(3 << 18) | 2 << 18).to_bytes(8, "little")
            print(f"{time.time() - start:7.2f} the kind of system was {kind:#x}", flush=True)
            continue
        again = l.startswith("until ") and l[6:]
        l = again or l
        for _ in range(30 if again else 1):
            deadline = max(deadline, time.time() + 200)
            status = lib.ask_run(folder.encode(), 3, 7070, (l if l[0] == "{" else json.dumps({"op": "exec", "argv": ["/bin/sh", "-c", l]})).encode(), out, 60000, 180000)
            if not status: break
            if again: time.sleep(5)
        print(f"{time.time() - start:7.2f} COMMAND {l!r} status {status} after {time.time() - t:.2f} s:\n{out.value.decode(errors='replace')}", flush=True)
        if l[0] == "{": time.sleep(40)
    state, deadline = "the commands were answered", time.time()


if lay.get("ecam"):
    os.environ.setdefault("UVM_PCI_LOG", "1")
    folder = tempfile.mkdtemp(prefix="uvm-", dir="/tmp")
    listener = lib.ask_listen(folder.encode(), 7071)
    pci = Pci(lay["ecam"], lay["ecam_size"], lay["pci_mem"], lay["pci_mem_size"], lay["msi_frame"], 0x80, 128, Pci._fields_[7][1](pci_ram), Pci._fields_[8][1](pci_interrupt), None)
    lib.pci_access.restype = C.c_bool
    lib.pci_access.argtypes = [C.c_uint64, C.c_uint, C.c_bool, C.POINTER(C.c_uint64)]
    if listener < 0 or lib.pci_start(C.byref(pci), 3, folder.encode()): sys.exit("the PCI device couldn't start")
    for d in disks:
        if lib.pci_add_disk(d.encode(), True): sys.exit("the disk couldn't be added")
    if lay.get("net"):
        switch = subprocess.Popen(["gvproxy", "-listen-vfkit", f"unixgram://{folder}/net.sock", "-ssh-port", "-1"], stdout=open(f"{work}/net.txt", "w"), stderr=subprocess.STDOUT)
        if lib.pci_add_net_at(f"{folder}/net.sock".encode(), bytes.fromhex("5a94efe40cee")): sys.exit("the network card couldn't be added")


class Card(C.Structure):
    _fields_ = [("pa", C.c_uint64), ("len", C.c_uint64), ("irq", C.c_uint32)]


class Gfx(C.Structure):
    _fields_ = [("card", Card), ("mapper", Card), ("ram", C.c_void_p), ("ram_pa", C.c_uint64), ("ram_len", C.c_uint64), ("width", C.c_int), ("height", C.c_int), ("per_inch", C.c_int),
                ("interrupt", Pci._fields_[8][1]), ("ctx", C.c_void_p), ("frame", C.c_void_p), ("picture", C.c_char_p), ("pointer", C.CFUNCTYPE(None, C.c_void_p, C.c_int, C.c_int))]


counts = collections.Counter()


@Pci._fields_[8][1]
def gfx_interrupt(_, i): counts[f"interrupt {i}"] += 1; raised.append(i)
@Gfx._fields_[-1][1]
def gfx_pointer(image, x, y): print(f"{time.time() - start:7.2f} pointer {'shown' if image else 'hidden'}, hot spot {x} {y}", flush=True)


if lay.get("gfx0"):
    size = (1280, 800, 110) if lay.get("display") else (0, 0, 110)
    gfx = Gfx(Card(lay["gfx0"], lay["gfx0_len"], lay["gfx0_irq"]), Card(lay["gfx1"], lay["gfx1_len"], lay["gfx1_irq"]), base_pointer, RAM, RAM_SIZE, *size,
              gfx_interrupt, None, None, f"{work}/picture.png".encode(), gfx_pointer)
    lib.gfx_access.restype, lib.gfx_frames.restype = C.c_bool, C.c_ulong
    lib.gfx_access.argtypes = [C.c_uint64, C.c_uint, C.c_bool, C.POINTER(C.c_uint64)]
    print("graphics card:", "made" if not lib.gfx_start(C.byref(gfx)) else "failed", size, flush=True)


def gfx_access(pa, size, write, box):
    if not lay.get("gfx0") or not lay["gfx0"] <= pa < lay["gfx1"] + lay["gfx1_len"]: return False
    if not lib.gfx_access(pa, size, write, box): return False
    counts["card" if pa < lay["gfx1"] else "mapper"] += 1
    if counts[pa, write] < 2 or os.environ.get("GFX_LOG"): print(f"{time.time() - start:7.2f} gfx {'write' if write else 'read '} {pa - lay['gfx0']:#x} {size} {box._obj.value:#x}", flush=True)
    counts[pa, write] += 1
    return True


def device_access():
    """Answers the access that has just faulted, if it was to a device, and returns from the fault. Only the encryption device
    does anything; the others read as zero."""
    global line
    if sysreg("ESR_EL1") >> 26 != 0x25: return False
    va, elr = sysreg("FAR_EL1"), sysreg("ELR_EL1")
    r = re.search(r"gpa: (0x[0-9a-f]+)", hmp(f"gva2gpa {va:#x}"))
    pa = int(r.group(1), 16) if r else 0
    if not 0x10000000 <= pa < 0x40000000: return False
    if pa >> 14 not in pages: pages.add(pa >> 14); print(f"        first access to {pa:#x} from {where(elr)}", flush=True)
    ours = lay["aes"] <= pa < lay["aes"] + 0x4000
    a, word = Access(), int.from_bytes(bytes.fromhex(cmd(f"m{elr:x},4")), "little")
    if not lib.decode_access(word, C.byref(a)) or a.simd: sys.exit(f"undecoded access {word:#x} at {where(elr)}")
    values, box = {}, C.c_uint64()
    for i in range(a.count):
        box.value = reg(a.rt[i]) if not a.load and a.rt[i] < 31 else 0
        if gfx_access(pa + i * a.size, a.size, not a.load, C.byref(box)) or lay.get("ecam") and lib.pci_access(pa + i * a.size, a.size, not a.load, C.byref(box)):
            if a.load: values[a.rt[i]] = box.value
            continue
        for o in range(0, a.size, 4):
            off = pa - lay["aes"] + i * a.size + o
            if a.load:
                got = lib.aes_read(C.byref(engine), off) if ours else 0
                values[a.rt[i]] = values.get(a.rt[i], 0) | got << 8 * o
            elif ours: lib.aes_write(C.byref(engine), off, (reg(a.rt[i]) if a.rt[i] < 31 else 0) >> 8 * o & 0xffffffff)
    if a.writeback: values[a.rn] = reg(a.rn) + a.offset
    now = lib.aes_interrupt(C.byref(engine))
    if now != line:
        line = now
        physical(lay["gicd"] + (0x200 if now else 0x280) + intid // 32 * 4, data=(1 << intid % 32).to_bytes(4, "little"))
    x = lay["set_elr_reg"]
    values.setdefault(x, reg(x))
    setreg(x, elr + 4); setreg(32, lay["set_elr"]); step(0)
    for r, v in values.items():
        if r < 31: setreg(r, v & (1 << 64) - 1)
    setreg(32, lay["eret"])
    return True


def trace(depth=9):
    out, fp = [reg(30)], reg(29)
    for _ in range(depth):
        r = read64(fp)
        if not r or not r[1]: break
        fp = r[0]
        out.append(r[1])
    return [where(a | 0xffff800000000000) for a in out]


cmd("qSupported:qXfer:features:read+")


def feature(name):
    out = ""
    while True:
        r = cmd(f"qXfer:features:read:{name}:{len(out):x},ffb")
        if not r or r[0] not in "lm": return out
        out += r[1:]
        if r[0] == "l": return out


sysregs = {}
for x in re.findall(r'href="([^"]+)"', feature("target.xml")):
    for r in re.findall(r"<reg [^>]*>", feature(x)):
        a = dict(re.findall(r'(\w+)="([^"]*)"', r))
        if "regnum" in a: sysregs[a["name"]] = int(a["regnum"])
print("registers:", {n: sysregs.get(n) for n in ("cpsr", "VBAR_EL1", "ESR_EL1", "FAR_EL1", "ELR_EL1", "SPSR_EL1", "SP_EL0")}, len(sysregs))
actions = {va: ("reg", w) for va, w in impdef.items()}
for a, n in syms:
    if n in WAITS or any(m in n for m in MATCHES): actions[a] = ("wait", n)
    elif n in TEXTS: actions[a] = ("text", n)
    elif LOOKUPS.get(n): actions[a] = ("lookup", n)
    if n in CALLS: actions[a] = ("call", n)
# rig/skip: "RUN SYMBOL VALUE": that function answers VALUE at once in the run of that name.
for l in open("rig/skip") if os.path.exists("rig/skip") else ():
    run, name, value = l.split()
    if run == os.path.basename(work): actions.update({a: ("skip", name, int(value, 0)) for a, n in syms if n == name})
for va in [v for v in actions if actions[v][0] == "reg"]: actions[va + to_pa] = actions[va]
for a in actions: cmd(f"Z0,{a:x},4")
print(f"started, {len(actions)} stops, {len(syms)} names; lookups:", *[k[1] for k in actions.values() if k[0] == "lookup"], flush=True)
start = time.time()
answered, dropped = threading.Event(), set()
if lay.get("ecam"): threading.Thread(target=ask, daemon=True).start()
deadline, state, seen = start + (max(seconds, 1150) if lay.get("ecam") else seconds), "time limit", collections.Counter()
pending, vectors, first_program, slept = {}, [], False, collections.Counter()


def look():
    global deadline, state
    t = open(serial, errors="replace").read()
    for word, more, why in (("panic(", 5, "kernel panic"), ("/sbin/launchd", AFTER, "launchd started")):
        if word in t and state == "time limit": state, deadline = why, min(deadline, time.time() + more)


tick = 0
while time.time() < deadline:
    if time.time() > tick: look(); tick = time.time() + 2
    send("c")
    r, held = None, False
    while r is None and time.time() < deadline:
        r = recv(min(0.05 if lay.get("ecam") else 2, max(0.01, deadline - time.time())))
        if r is None and time.time() > tick: look(); tick = time.time() + 2
        if r is None and raised: s.sendall(b"\x03"); r = recv(5); held = True
    if r is None: s.sendall(b"\x03"); recv(5); break
    stopped(r)
    if raised: deliver()
    if held and r.startswith("T02"): continue
    pc = reg(32)
    if answered.is_set() and not dropped:
        # With rig/keep the waits stay in sight while the questions are answered.
        dropped = {a for a, k in actions.items() if k[0] == "lookup" or k[0] == "wait" and not os.path.exists("rig/keep")} | set(pending)
        for a in dropped:
            cmd(f"z0,{a:x},4"); actions.pop(a, None)
        pending.clear()
    if pc in dropped: continue
    if vectors and pc == vectors[0] + 0x400:
        print(f"{time.time() - start:7.2f} first program made its first call or fault", flush=True)
        cmd(f"z0,{pc:x},4"); first_program = True
        if state == "time limit": state, deadline = "launchd started", min(deadline, time.time() + AFTER)
        continue
    if pc in vectors:
        if not device_access(): step(pc)
        continue
    kind = actions.get(pc)
    if kind and kind[0] != "reg" and pc >> 40 and (base := sysreg("VBAR_EL1")) not in vectors:
        for v in vectors + ([vectors[0] + 0x400] if vectors else []): cmd(f"z0,{v:x},4")
        vectors = [base, base + 0x200]
        for v in vectors + ([] if first_program else [base + 0x400]): cmd(f"Z0,{v:x},4")
    if pc in pending:
        sp = reg(31)
        for w in [w for w in pending[pc] if w[0] == sp]:
            pending[pc].remove(w)
            if reg(0) & (0xffffffff if w[2] else ~0) == w[2] and not seen[w[1]]:
                print(f"{time.time() - start:7.2f} missing {w[1][1]!r} ({w[1][0]}) asked by {where(pc)}", flush=True)
                seen[w[1]] += 1
            elif w[1][1].startswith("/") and not seen[w[1]]:
                print(f"{time.time() - start:7.2f} opened {w[1][1]!r} for {where(pc)}", flush=True)
                seen[w[1]] += 1
        if not pending[pc]: del pending[pc]
        if not kind:
            if pc in pending: step(pc)
            else: cmd(f"z0,{pc:x},4")
            continue
    if not kind: state = f"unexpected stop {r} at {where(pc)}"; break
    if kind[0] == "reg":
        w = kind[1]
        name = f"s{2 + (w >> 19 & 1)}_{w >> 16 & 7}_c{w >> 12 & 15}_c{w >> 8 & 15}_{w >> 5 & 7}"
        if not seen[pc]: print(f"{time.time() - start:7.2f} {'read ' if w >> 21 & 1 else 'write'} {name} at {where(pc)}", flush=True)
        seen[pc] += 1
        if w >> 21 & 1 and w & 31 != 31: setreg(w & 31, 0)
        setreg(32, pc + 4)
        continue
    if kind[0] == "skip":
        if seen[kind] < 4: print(f"{time.time() - start:7.2f} SKIPPED {kind[1]} with {kind[2]:#x} for " + " < ".join(trace(8)), flush=True)
        seen[kind] += 1
        setreg(0, kind[2])
        setreg(32, reg(30) | 0xffff800000000000)
        continue
    if kind[0] == "call":
        shown = []
        for i, c in enumerate(CALLS[kind[1]]):
            v = reg(i)
            if c == "s": shown.append(repr(text(v)) if v else "NULL")
            elif c == "o": shown.append(repr(text((read64((v | 0xffff800000000000) + 16) or [0])[0])) if v else "NULL")
            elif c == "d" and v:
                at, n = read64(v) or (0, 0)
                shown.append(f"{n}:{physical_or_virtual(at, min(n, 256)).hex()}")
            elif c == "x": shown.append(f"{v:#x}")
        if seen[kind[1]] < 40: print(f"{time.time() - start:7.2f} CALL {kind[1]} {' '.join(shown)} < " + " < ".join(trace(4)), flush=True)
        seen[kind[1]] += 1
        step(pc)
        continue
    if kind[0] == "text":
        said = formatted()
        if "PE_halt_restart type, 10" in said:
            for m in list(re.finditer(rb"panic\(cpu [^\0]{20,1500}|[^\0\n]{0,200}boot.task[^\0\n]{0,300}", memory))[:12]:
                print("    in memory:", m.group().decode(errors="replace")[:1500], flush=True)
        if kind[1] == "panic" and state != "kernel panic": state, deadline = "kernel panic", min(deadline, time.time() + 5)
        if seen["text"] < 400 and seen[said] < 6: print(f"{time.time() - start:7.2f} {kind[1]}: {said}" + (" < " + " < ".join(trace(12)) if kind[1] == "panic" or "restart GPU" in said else ""), flush=True)
        seen["text"] += seen[said] < 6
        seen[said] += 1
    elif kind[0] == "lookup":
        arg, miss = LOOKUPS[kind[1]]
        seen["lookup"] += 1
        back = reg(30) | 0xffff800000000000
        if seen["lookup"] < 60000:
            if back not in pending and back not in actions: cmd(f"Z0,{back:x},4")
            pending.setdefault(back, []).append((reg(31), (kind[1].split("Entry")[-1][:22], text(reg(arg))), miss))
    else:
        key = (kind[1], *trace(5))
        if kind[1] == "IOSleep":
            before = read64((reg(30) | 0xffff800000000000) - 16)
            if "ignition" in key[1] and not seen[key]:
                back = reg(30) | 0xffff800000000000
                print("        code before " + where(back) + ": " + " ".join(f"{w >> k & 0xffffffff:08x}" for i in range(0x90, 0, -16) for w in read64(back - i) or (0, 0) for k in (0, 32)), flush=True)
                print("        at " + hex(back) + ", registers " + " ".join(f"x{n}={reg(n):x}" for n in range(8, 29)), flush=True)
            slept[(key[1], reg(0), first_program, " ".join(f"{w >> k & 0xffffffff:08x}" for w in before for k in (0, 32)))] += 1
        if not seen[key] and len(seen) < 3000: print(f"{time.time() - start:7.2f} {key[0]} < " + " < ".join(key[1:]), flush=True)
        if not seen[key] and any(m in kind[1] for m in MATCHES) and any("XART" in k or "KeyStore" in k for k in key):
            print(f"        it waits for {names_in(reg(0))}, limit {reg(1):#x}, all of it: " + " < ".join(trace(24)), flush=True)
        seen[key] += 1
    step(pc)

pc = reg(32)
print(f"{seen['lookup']} lookups by name")
print(f"ended after {time.time() - start:.1f} s: {state}; {where(pc)}; now: " + " < ".join(trace()))
for (who, ms, after, code), n in slept.items(): print(f"slept {n} times {ms} ms in {who}{' after the first program' if after else ''}, call {code}")
print(f"encryption device: {engine.commands} commands, {engine.failures} failed")
if lay.get("gfx0"): sys.stdout.flush(); lib.gfx_finish(); C.CDLL(None).fflush(None); print("graphics:", {k: v for k, v in counts.items() if isinstance(k, str)}, "frames", lib.gfx_frames())
hmp("log int,unimp"); send("c"); time.sleep(2); s.sendall(b"\x03"); recv(5); hmp("log none")
log = open(notes, errors="replace").read()
print("exceptions in 2 s:", dict(collections.Counter(re.findall(r"Taking exception (.*?) on", log))))
print("--- console")
t = open(serial, errors="replace").read()
print(t if len(t) < 60000 else t[:30000] + "\n[...]\n" + t[-30000:])
print("--- QEMU notes")
for l, n in collections.Counter(l for l in log.splitlines() if "xception" not in l and not l.startswith("...")).most_common(20): print(n, l)
q.kill(); lay.get("net") and switch.kill()
