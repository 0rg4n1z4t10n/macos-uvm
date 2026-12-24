#!/usr/bin/env python3
"""gsh.py [-t SECONDS] [-i LOCAL_FILE] [-o LOCAL_FILE] 'SCRIPT' | -: run a bash
script in the VM over TCP (guest/tcpd.pl); -i is its stdin, -o takes its output."""
import argparse, os, re, socket, sys, threading, time
# macOS 15 answers "No route to host" to programs without the Local Network
# permission; root doesn't need it.
if sys.platform == "darwin" and os.geteuid(): os.execvp("sudo", ["sudo", sys.executable] + sys.argv)
ap = argparse.ArgumentParser()
ap.add_argument("-t", type=float, default=120); ap.add_argument("-i"); ap.add_argument("-o"); ap.add_argument("cmd")
a = ap.parse_args()
cmd = (sys.stdin.read() if a.cmd == "-" else a.cmd).encode()
def ip():
    try: return os.environ.get("VMIP") or re.findall(r"ip_address=(\S+)", open("/var/db/dhcpd_leases").read())[0]
    except IndexError: raise OSError("no DHCP lease yet")
end = time.time() + a.t
while True:
    try: s = socket.create_connection((ip(), 7000), 5); break
    except OSError as e:
        if time.time() > end: sys.exit("gsh: no connection: %s" % e)
        time.sleep(1)
def feed():
    try:
        s.sendall(b"%d\n" % len(cmd) + cmd)
        if a.i:
            with open(a.i, "rb") as f: s.sendfile(f)
        s.shutdown(socket.SHUT_WR)
    except OSError: pass
threading.Thread(target=feed, daemon=True).start()
out = open(a.o, "wb") if a.o else sys.stdout.buffer
tail = b""
while True:
    s.settimeout(max(0.1, end - time.time()))
    try: b = s.recv(1 << 16)
    except (TimeoutError, socket.timeout): out.write(tail); out.flush(); print("gsh: timed out", file=sys.stderr); sys.exit(124)
    if not b: break
    tail += b; out.write(tail[:-16]); out.flush(); tail = tail[-16:]
m = re.search(rb"\nrc=(\d+)\n$", tail)
out.write(tail[:m.start()] if m else tail); out.flush()
if not a.o: print()
sys.exit(int(m[1]) if m else 1)
