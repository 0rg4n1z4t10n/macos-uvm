#!/usr/bin/env python3
"""Run a command in the VM over vsock (recovery/vsockd.pl, port 1024) through the
VMM's vsock socket VMDIR/vsock/connect; standard input goes to the command.
Usage: vsock.py [-d VMDIR] [-p PORT] [-w SECONDS] COMMAND...  (-w: retry connecting)"""
import argparse, os, socket, sys, threading, time

ap = argparse.ArgumentParser()
ap.add_argument("-d", "--dir", default=os.path.join(os.environ.get("OUT", "out"), "vm"))
ap.add_argument("-p", "--port", type=int, default=1024)
ap.add_argument("-w", "--wait", type=float, default=0)
ap.add_argument("cmd", nargs="+")
a = ap.parse_args()

deadline = time.time() + a.wait
while True:
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(3)
    try:
        s.connect(os.path.join(a.dir, "vsock", "connect"))
        s.sendall(b"%08x.%08x\n" % (3, a.port))
        s.sendall(" ".join(a.cmd).encode() + b"\n")
        if s.recv(1) == b"\x06":
            s.settimeout(None)
            break
        s.close()
    except OSError:
        s.close()
    if time.time() > deadline:
        sys.exit("vsock: no answer on port %d" % a.port)
    time.sleep(0.2)

def feed():
    try:
        if not sys.stdin.isatty():
            while True:
                b = sys.stdin.buffer.read1(1 << 20)
                if not b:
                    break
                s.sendall(b)
        s.shutdown(socket.SHUT_WR)
    except OSError:
        pass

threading.Thread(target=feed, daemon=True).start()
out = sys.stdout.buffer
b = s.recv(1 << 20)
while b:
    out.write(b); out.flush()
    b = s.recv(1 << 20)
out.flush()
os._exit(0)
