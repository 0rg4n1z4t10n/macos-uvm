#!/usr/bin/env python3
"""Run a shell command in the VM through uvm-agent.

Usage: guest.py [-t SECONDS] [-i LOCAL_FILE] IP COMMAND...
stdout and stderr of the command are passed on, its exit status is ours.
"""
import argparse, json, socket, struct, sys, time

ap = argparse.ArgumentParser()
ap.add_argument("-t", type=float, default=600)
ap.add_argument("-i")
ap.add_argument("ip")
ap.add_argument("command", nargs="+")
a = ap.parse_args()
s = socket.create_connection((a.ip, 7070), 15)
s.settimeout(a.t)


def send(kind, body=b""):
    s.sendall(struct.pack(">BI", kind, len(body)) + body)


send(1, json.dumps({"op": "exec", "argv": ["/bin/bash", "-c", " ".join(a.command)], "env": {},
                    "tty": False, "rows": 24, "cols": 80}).encode())
if a.i:
    with open(a.i, "rb") as f:
        while chunk := f.read(1 << 20):
            send(2, chunk)
send(3)
r, status, end = s.makefile("rb"), 1, time.time() + a.t
try:
    while time.time() < end:
        h = r.read(5)
        if len(h) < 5:
            break
        kind, n = struct.unpack(">BI", h)
        body = r.read(n)
        if kind == 4:
            sys.stdout.buffer.write(body); sys.stdout.flush()
        elif kind == 5:
            sys.stderr.buffer.write(body); sys.stderr.flush()
        elif kind == 8:
            print("agent:", body.decode(errors="replace"), file=sys.stderr)
        elif kind == 6:
            status = json.loads(body)["status"]
            break
except (TimeoutError, socket.timeout):
    print("[no output for %d s, gave up]" % a.t, file=sys.stderr)
    status = 124
sys.exit(status)
