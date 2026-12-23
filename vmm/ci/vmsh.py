#!/usr/bin/env python3
"""Run a command in the VM that vm-up.sh started, over its serial shell.

  vmsh.py [-d VMDIR] [-t SECONDS] COMMAND...     run COMMAND with bash in the VM
  vmsh.py [-d VMDIR] [-t SECONDS] -              run the script on stdin
  vmsh.py [-d VMDIR] --put LOCAL GUEST_PATH      copy a file into the VM

Prints the command's output and exits with its exit code (124: timed out).
Protocol: see vmm/recovery/shell.sh.
"""
import argparse, base64, errno, fcntl, os, re, sys, time

ap = argparse.ArgumentParser()
ap.add_argument("-d", "--vmdir", default=os.environ.get("VMDIR") or os.path.join(os.environ.get("OUT", "out"), "vm"))
ap.add_argument("-t", "--timeout", type=int, default=600)
ap.add_argument("--put", nargs=2, metavar=("LOCAL", "GUEST_PATH"))
ap.add_argument("cmd", nargs="*")
a = ap.parse_args()

log = os.path.join(a.vmdir, "serial.log")
try:
    fifo = os.open(os.path.join(a.vmdir, "stdin"), os.O_WRONLY | os.O_NONBLOCK)
except OSError as e:
    sys.exit("vmsh: no VM running in %s (%s)" % (a.vmdir, errno.errorcode.get(e.errno, e.errno)))
fcntl.fcntl(fifo, fcntl.F_SETFL, fcntl.fcntl(fifo, fcntl.F_GETFL) & ~os.O_NONBLOCK)
fh = open(log, "rb")
fh.seek(0, 2)
buf = b""


def lines(deadline):
    global buf
    while time.time() < deadline:
        chunk = fh.read()
        if not chunk:
            time.sleep(0.01)
            continue
        buf += chunk
        while b"\n" in buf:
            raw, buf = buf.split(b"\n", 1)
            text = raw.decode("utf-8", "replace")
            yield text.split(" ", 1)[1] if re.match(r"^ *\d+\.\d+ ", text) else text
    raise TimeoutError


def send(line):
    os.write(fifo, (line + "\n").encode())


def wait_for(pattern, seconds):
    rx = re.compile(pattern)
    for text in lines(time.time() + seconds):
        m = rx.search(text)
        if m:
            return m


ident = "%d%03d" % (os.getpid() % 100000, int(time.time() * 1000) % 1000)
if a.put:
    payload = open(a.put[0], "rb").read()
elif a.cmd and a.cmd != ["-"]:
    payload = " ".join(a.cmd).encode() + b"\n"
else:
    payload = sys.stdin.buffer.read()
b64 = base64.b64encode(payload).decode()
for seq, i in enumerate(range(0, len(b64), 760)):
    for attempt in range(3):
        send("UVMX %s %d %s" % (ident, seq, b64[i:i + 760]))
        try:
            wait_for(r"UVM-K %s %d\b" % (ident, seq), 10)
            break
        except TimeoutError:
            if attempt == 2:
                sys.exit("vmsh: no answer from the VM's shell")
if a.put:
    send("UVMPUT %s %s" % (ident, base64.b64encode(a.put[1].encode()).decode()))
    m = wait_for(r"UVM-END %s rc=(\d+)(.*)" % ident, 60)
    print("put %s -> %s:%s" % (a.put[0], m.group(1), m.group(2)))
    sys.exit(int(m.group(1)))
send("UVMRUN %s %d" % (ident, a.timeout))
out_rx = re.compile(r"UVM-O %s (.*)" % ident)
end_rx = re.compile(r"UVM-END %s rc=(\d+)" % ident)
try:
    for text in lines(time.time() + a.timeout + 30):
        m = out_rx.search(text)
        if m:
            print(m.group(1), flush=True)
            continue
        m = end_rx.search(text)
        if m:
            sys.exit(int(m.group(1)))
except TimeoutError:
    sys.exit(124)
