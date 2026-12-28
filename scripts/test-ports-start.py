#!/usr/bin/env python3
"""uvm-start for test-ports.sh: the recovery base's agent on this machine is the guest, and this program is the VMM's
part: vsock/connect, the published ports (to this machine's own ports, as guest and host are the same), vmm.err, and the
writes= file as block_cow.c opens it (kept when it belongs to the base disk, emptied otherwise; its path in writes-path)."""
import json, os, re, signal, socket, struct, subprocess, sys, threading, time

ARM64 = ["kernel.raw", "kernel-placed.raw", "kernel-places.raw", "devicetree.raw", "base-trust.raw", "base-volume.txt"]
if sys.argv[1] == "--make-base":
    os.makedirs(sys.argv[2], exist_ok=True)
    for name in ["base.img"] + ARM64:
        with open(os.path.join(sys.argv[2], name), "ab") as f:
            f.truncate(1 << 20 if name == "base.img" else 64)
    if os.environ.get("ROOM"):
        open(os.path.join(sys.argv[2], "base-volume.txt"), "w").write("room %s\n" % os.environ["ROOM"])
    sys.exit(0)
base, vm = sys.argv[1:3]
if os.path.basename(base) == "base.img":
    missing = [n for n in ARM64 if not os.path.exists(os.path.join(os.path.dirname(base), n))]
    if missing:
        sys.stderr.write("uvm-start: missing beside the image: %s\n" % missing)
        sys.exit(2)
os.chdir(vm)
os.makedirs("vsock", exist_ok=True)
events = os.fdopen(int(os.environ["EVENTS_FD"]), "w", buffering=1)
err = open("vmm.err", "w", buffering=1)


def say(event, **more):
    events.write(json.dumps({"event": event, "time": time.time(), **more}) + "\n")


def pump(a, b):
    try:
        while data := a.recv(65536):
            b.sendall(data)
        b.shutdown(socket.SHUT_WR)
    except OSError:
        pass


def join(a, b):
    back = threading.Thread(target=pump, args=(b, a), daemon=True)
    back.start()
    pump(a, b)
    back.join()
    a.close(), b.close()


def serve(listener, connect):
    def one(client):
        try:
            there = connect(client)
        except OSError:
            return client.close()
        join(client, there)
    while True:
        threading.Thread(target=one, args=(listener.accept()[0],), daemon=True).start()


def to_agent(client):
    line = b""
    while not line.endswith(b"\n"):
        line += client.recv(1)
    assert line == b"00000003.00001b9e\n", line
    there = socket.socket(socket.AF_UNIX)
    there.connect("vsock/agent.sock")
    return there


def open_writes(path):
    st = os.stat(base)
    pages = (st.st_size + 4095) // 4096
    want = b"UVMCOW1\0" + struct.pack("<QQQ", st.st_size, st.st_size, st.st_mtime_ns)
    with open(path, "a+b") as f:
        f.seek(0, 2)
        if f.tell() == pages * 4096 + (pages + 7) // 8 + 32:
            f.seek(-32, 2)
            if f.read(32) == want:
                return
        if f.tell():
            err.write(f"{path}: belongs to another disk, starting anew\n")
        f.truncate(0)
        f.truncate(pages * 4096 + (pages + 7) // 8)
        f.seek(0, 2)
        f.write(want)


writes = os.environ.get("WRITES", "disk.writes")
open_writes(writes)
open("writes-path", "w").write(os.path.abspath(writes) + "\n")
say("started", pid=os.getpid(), system_id=open("system-id").read().strip())
if os.environ.get("TEST_RECORD"):
    record = os.environ["TEST_RECORD"]
    disks = [d for d in os.environ.get("DISKS", "").split(",") if d]
    json.dump({k: os.environ.get(k, "") for k in ("DISKS", "SHARES", "MORE_BOOT_ARGS", "BOOT_ARGS")}, open(record + "/start.json", "w"))
    for d in disks:
        real = os.path.realpath(re.sub(":ro$", "", d))
        if os.path.basename(real).startswith("share-"):
            open(record + "/" + os.path.basename(real) + ".mode", "w").write(oct(os.stat(real).st_mode & 0o777))
            with open(real, "rb") as f, open(record + "/" + os.path.basename(real), "wb") as out:
                out.write(f.read())
shares = [line for line in os.environ["SHARES"].split("\n") if line]
for line in shares:
    tag, path = line.split("=", 1)
    path = re.sub(":ro$", "", path)
    open("/tmp/uvm-share-" + tag, "w").write(path)
    open(os.path.join(os.path.dirname(path.rstrip("/")), "shares"), "w").write("\n".join(shares) + "\n")
for spec in ("" if os.environ.get("TEST_OLD_VMM") else os.environ["PORTS"]).split():
    ip, host, guest = re.fullmatch(r"\[?([^]]*)\]?:(\d+):(\d+)", spec).groups()
    listener = socket.socket(socket.AF_INET6 if ":" in ip else socket.AF_INET)
    listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    try:
        listener.bind((ip, int(host)))
    except OSError as e:
        err.write(f"uvm-vmm: cannot publish port {ip}:{host}: {e.strerror}\n")
        say("exited", code=15)
        sys.exit(15)
    listener.listen()
    err.write(f"uvm-vmm: port {ip}:{listener.getsockname()[1]} -> {guest}\n")
    threading.Thread(target=serve, args=(listener, lambda _, port=int(guest): socket.create_connection(("127.0.0.1", port))), daemon=True).start()

listener = socket.socket(socket.AF_UNIX)
listener.bind("vsock/connect")
listener.listen()
threading.Thread(target=serve, args=(listener, to_agent), daemon=True).start()
agent = subprocess.Popen(["sleep", "1000"]) if os.environ.get("TEST_SILENT") else subprocess.Popen([os.environ["UVM_GUEST_AGENT"], "agent", "--unix", vm + "/vsock/agent.sock", "--ready", vm + "/vsock/00000002.00001b9f", "--no-vsock"])


def off(*_):
    agent.kill()
    say("exited", code=0)
    os._exit(0)


# TEST_STUCK=FILE: a VMM that ignores the power-off, as killtrace.sh on Linux found; its pid and the agent's go to FILE.
stuck = os.environ.get("TEST_STUCK")
if stuck:
    open(stuck, "a").write("%d %d\n" % (os.getpid(), agent.pid))
for s in (signal.SIGTERM, signal.SIGQUIT, signal.SIGINT):
    signal.signal(s, signal.SIG_IGN if stuck else off)
agent.wait()
off()
