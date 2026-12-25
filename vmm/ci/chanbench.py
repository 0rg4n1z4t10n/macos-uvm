#!/usr/bin/env python3
"""Compare the control channels of a running uvm-vmm guest.

  chanbench.py [--vsock VMDIR] [--unix [NAME=]PATH]... [--stream [NAME=]PATH]...
               [--ssh [USER@]HOST[:PORT] | --ssh-vsock VMDIR[:PORT]]
               [--ssh-key FILE] [--ssh-option OPTION]...
               [-n ROUNDS] [--seconds S] [--only TEST,...] [--json FILE]

Every channel becomes a column of the table on standard output; --json appends one
JSON line per result. --stream takes what uvmctl.py's --stream takes (NAME=console.sock
for the virtio console, NAME=WRITE,READ for a serial port). --ssh-vsock reaches sshd
through uvmctl.py proxy. ssh is measured twice: a new connection for each command
(ssh), and through a ControlMaster connection (ssh+cm).

Rows:
  connect    vsock/unix: the local connect call only, as the VMM accepts before the
             guest answers; ssh: until the server's banner
  ping       a new agent connection, a request and its answer
  echo       one byte to a running cat and back: the channel's own latency
  true, sh   run /usr/bin/true, or /bin/sh -c :, to its exit code
  Nx true    N commands at once, until the last one is done
  to guest, from guest
             MB/s into cat > /dev/null, and out of dd if=/dev/zero
  echo/ping while to, while from
             the same latency while one bulk stream runs on the channel (ssh: one
             command per ping)
Checks (ok, or what was wrong): data both ways, separate stderr, exit code, signal,
terminal size and its change.

The agent channels are measured inside this process, without the start of any program.
Each ssh command is a new ssh process on the host, whose start is part of the number:
that is what using ssh costs. Exits with 1 when a channel or a check failed.
"""
import argparse, binascii, fcntl, hashlib, json, os, pty, re, shlex, shutil, signal
import socket, statistics, struct, subprocess, sys, tempfile, termios, threading, time

import uvmctl
from uvmctl import STDERR, STDOUT, Failure, TimedOut, after, left

LIMIT = 30
TOOLS = "cat dd md5 md5sum cksum stty perl sleep true"
TRUE = "/usr/bin/true"


class AgentChannel:
    def __init__(self, name, open_endpoint):
        self.name = name
        self.ep = open_endpoint()
        self.local_connect = not isinstance(self.ep, uvmctl.StreamEndpoint)

    def connect_time(self):
        if not self.local_connect:
            return None
        start = time.perf_counter()
        conn = self.ep.connect(after(LIMIT))
        took = time.perf_counter() - start
        conn.close()
        return took

    def ping(self):
        uvmctl.ping(self.ep, LIMIT)

    def start(self, argv, size=None):
        return uvmctl.Command(self.ep, uvmctl.exec_request(argv, size=size), LIMIT)

    def close(self):
        self.ep.close()


class SshCommand:
    chunk = 1 << 16

    def __init__(self, args, size):
        self.status = self.error = None
        self.tty = None
        pipes = [subprocess.PIPE] * 3
        if size:
            self.tty, slave = pty.openpty()
            fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", *size, 0, 0))
            uvmctl.tty.setraw(slave)
            pipes = [slave, slave, subprocess.PIPE]
        self.p = subprocess.Popen(args, stdin=pipes[0], stdout=pipes[1], stderr=pipes[2], bufsize=0,
                                  start_new_session=bool(size))
        if size:
            os.close(slave)
            self.fin, self.outs = self.tty, {self.tty: STDOUT, self.p.stderr.fileno(): STDERR}
        else:
            self.fin = self.p.stdin.fileno()
            self.outs = {self.p.stdout.fileno(): STDOUT, self.p.stderr.fileno(): STDERR}
        os.set_blocking(self.fin, False)

    def write(self, data, deadline=None):
        if self.p.stdin and self.p.stdin.closed:
            raise Failure("closed")
        uvmctl.write_all(self.fin, data, deadline)

    def close_stdin(self, deadline=None):
        self.p.stdin.close()

    def resize(self, rows, cols):
        fcntl.ioctl(self.tty, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
        self.p.send_signal(signal.SIGWINCH)

    def read(self, deadline=None, keepalive=None):
        while self.outs:
            ready = uvmctl.select.select(list(self.outs), [], [], left(deadline))[0]
            for fd in ready:
                try:
                    data = os.read(fd, 1 << 18)
                except OSError:
                    data = b""
                if data:
                    return self.outs[fd], data
                del self.outs[fd]
        try:
            self.status = self.p.wait(left(deadline))
        except subprocess.TimeoutExpired:
            raise TimedOut("timed out")
        return None

    def close(self):
        if self.p.poll() is None:
            self.p.kill()
            self.p.wait()
        for f in (self.p.stdin, self.p.stdout, self.p.stderr):
            if f:
                try:
                    f.close()
                except OSError:
                    pass
        if self.tty is not None:
            os.close(self.tty)


class SshChannel:
    ping = None

    def __init__(self, name, target, port, options, proxy, master):
        self.name, self.host, self.port, self.proxy = name, target.rpartition("@")[2], port, proxy
        self.dir = self.master = None
        self.args = ["ssh", "-T", "-p", str(port), "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=no",
                     "-o", "UserKnownHostsFile=/dev/null", "-o", "LogLevel=ERROR", "-o", "ConnectTimeout=%d" % LIMIT]
        if proxy:
            self.args += ["-o", "ProxyCommand=" + shlex.join(proxy)]
        self.args += options
        if master:
            self.dir = tempfile.mkdtemp(prefix="uvmssh", dir="/tmp")
            control = ["-o", "ControlPath=%s/m" % self.dir]
            self.master = subprocess.Popen(self.args + control + ["-M", "-N", target], stdin=subprocess.DEVNULL)
            self.args += control + ["-o", "ControlMaster=no", target]
            deadline = after(LIMIT)
            while subprocess.run(self.args[:-1] + ["-O", "check", target], stdout=subprocess.DEVNULL,
                                 stderr=subprocess.DEVNULL).returncode:
                if self.master.poll() is not None or time.monotonic() > deadline:
                    self.close()
                    raise Failure("no ssh master connection")
                time.sleep(0.05)
        else:
            self.args += ["-o", "ControlMaster=no", "-o", "ControlPath=none", target]

    def connect_time(self):
        if self.master:
            return None
        start = time.perf_counter()
        if self.proxy:
            p = subprocess.Popen(self.proxy, stdin=subprocess.PIPE, stdout=subprocess.PIPE)
            try:
                banner = uvmctl.read_some(p.stdout.fileno(), after(LIMIT))
            finally:
                p.kill()
                p.wait()
                p.stdin.close()
                p.stdout.close()
        else:
            with socket.create_connection((self.host, self.port), LIMIT) as s:
                banner = s.recv(256)
        took = time.perf_counter() - start
        if not banner.startswith(b"SSH-"):
            raise Failure("no ssh banner")
        return took

    def start(self, argv, size=None):
        args = self.args[:-1] + (["-tt"] if size else []) + [self.args[-1]]
        return SshCommand(args + ["--", "exec " + shlex.join(argv)], size)

    def close(self):
        if self.master and self.master.poll() is None:
            subprocess.run(self.args[:-1] + ["-O", "exit", self.args[-1]], stdout=subprocess.DEVNULL,
                           stderr=subprocess.DEVNULL)
            try:
                self.master.wait(5)
            except subprocess.TimeoutExpired:
                self.master.kill()
                self.master.wait()
        if self.dir:
            shutil.rmtree(self.dir, True)


def finish(command, deadline, out=None):
    """Read to the end; returns (status, stdout, stderr)."""
    got = {STDOUT: bytearray(), STDERR: bytearray()}
    while True:
        item = command.read(deadline)
        if item is None:
            if command.error:
                raise uvmctl.AgentError(command.error, command.status)
            return command.status, bytes(got[STDOUT]), bytes(got[STDERR])
        if item[0] == STDOUT and out:
            out(item[1])
        else:
            got[item[0]] += item[1]


def call(ch, argv, stdin=None, limit=LIMIT):
    command = ch.start(argv)
    try:
        if stdin is None:
            close_quietly(command)
        else:
            threading.Thread(target=uvmctl.feed, args=(Feedable(command), stdin), daemon=True).start()
        return finish(command, after(limit))
    finally:
        command.close()


class Feedable:
    """What uvmctl.feed needs, for either kind of command."""

    def __init__(self, command):
        self.write, self.close_stdin = command.write, command.close_stdin


def close_quietly(command):
    try:
        command.close_stdin(after(LIMIT))
    except (Failure, OSError):
        pass


def must(ch, argv, stdin=None, limit=LIMIT):
    rc, out, err = call(ch, argv, stdin, limit)
    if rc:
        raise Failure("%s: exit code %s %s" % (argv[0], rc, err.decode("utf-8", "replace").strip()[:200]))
    return out


def summary(times):
    ms = sorted(t * 1e3 for t in times)
    return {"n": len(ms), "min": ms[0], "median": statistics.median(ms), "p95": ms[min(len(ms) - 1, int(len(ms) * .95))]}


def rounds(fn, count, seconds):
    """Up to count rounds, but no longer than seconds once three are done."""
    times = []
    end = time.perf_counter() + seconds
    while len(times) < count and (len(times) < 3 or time.perf_counter() < end):
        start = time.perf_counter()
        took = fn()
        times.append(time.perf_counter() - start if took is None else took)
    return summary(times)


class Echo:
    def __init__(self, ch):
        self.command = ch.start(["/bin/cat"])
        self()

    def __call__(self):
        deadline = after(LIMIT)
        self.command.write(b"x", deadline)
        got = self.command.read(deadline)
        if got != (STDOUT, b"x"):
            raise Failure("echo gave %r %s" % (got, self.command.error or ""))

    def close(self):
        self.command.close()


def sink_time(ch, size):
    block = bytes(1 << 16)
    command = ch.start(["/bin/sh", "-c", "echo go; exec cat > /dev/null"])
    try:
        command.read(after(LIMIT))
        start = time.perf_counter()

        def blocks():
            for i in range(0, size, len(block)):
                yield block[:size - i]
        threading.Thread(target=uvmctl.feed, args=(Feedable(command), blocks()), daemon=True).start()
        if finish(command, after(LIMIT * 4))[0] != 0:
            raise Failure("cat failed")
        return time.perf_counter() - start
    finally:
        command.close()


def source_time(ch, size):
    command = ch.start(["/bin/dd", "if=/dev/zero", "bs=4096", "count=%d" % (size // 4096)])
    try:
        close_quietly(command)
        count = [0, None, None]

        def out(data):
            count[1] = count[1] or time.perf_counter()
            count[0] += len(data)
            count[2] = time.perf_counter()
        first = time.perf_counter()
        rc = finish(command, after(LIMIT * 4), out)[0]
        if rc != 0 or count[0] != size:
            raise Failure("dd: exit code %s, %d of %d bytes" % (rc, count[0], size))
        return max(count[2] - count[1], 1e-6) if size > 1 << 20 else count[2] - first
    finally:
        command.close()


def throughput(measure, ch, seconds, most):
    size = 1 << 14
    while True:
        took = measure(ch, size)
        if took >= seconds / 2 or size >= most:
            return {"MB/s": size / took / 1e6, "bytes": size, "seconds": took}
        size = int(min(size * min(16, max(2, seconds / max(took, 1e-4))), most)) + 4095 & ~4095


class Bulk:
    """An endless stream in one direction."""

    def __init__(self, ch, to_guest):
        self.stop = threading.Event()
        self.moved = 0
        argv = ["/bin/sh", "-c", "echo go; exec cat > /dev/null"] if to_guest else ["/bin/dd", "if=/dev/zero", "bs=65536"]
        self.command = ch.start(argv)
        self.command.read(after(LIMIT))
        self.failed = None
        self.start = time.perf_counter()
        self.thread = threading.Thread(target=self.push if to_guest else self.pull, daemon=True)
        self.thread.start()
        time.sleep(0.2)

    def push(self):
        block = bytes(self.command.conn.chunk if hasattr(self.command, "conn") else 1 << 16)
        try:
            while not self.stop.is_set():
                self.command.write(block, after(LIMIT))
                self.moved += len(block)
        except (Failure, OSError, ValueError) as e:
            self.failed = e

    def pull(self):
        try:
            while not self.stop.is_set():
                self.moved += len(self.command.read(after(LIMIT))[1])
        except (Failure, OSError, ValueError, TypeError) as e:
            self.failed = e

    def end(self):
        self.stop.set()
        rate = self.moved / (time.perf_counter() - self.start) / 1e6
        self.thread.join(LIMIT)
        self.command.close()
        if self.failed:
            raise Failure("bulk stream: %s" % self.failed)
        return rate


def posix_cksum(data):
    n, tail = len(data), b""
    while n:
        tail += bytes([n & 255])
        n >>= 8
    table = []
    for i in range(256):
        c = i << 24
        for _ in range(8):
            c = (c << 1 ^ 0x04c11db7 if c & 0x80000000 else c << 1) & 0xffffffff
        table.append(c)
    crc = 0
    for b in data + tail:
        crc = (crc << 8 & 0xffffffff) ^ table[crc >> 24 ^ b]
    return crc ^ 0xffffffff


def check_data(ch, tools, rate):
    data = os.urandom(int(max(4096, min(4 << 20, rate * 1e6))))
    if "md5" in tools:
        ok = must(ch, ["md5", "-q"], data, 120).strip().decode() == hashlib.md5(data).hexdigest()
    elif "md5sum" in tools:
        ok = must(ch, ["md5sum"], data, 120).split()[0].decode() == hashlib.md5(data).hexdigest()
    elif "cksum" in tools:
        data = data[:1 << 19]
        ok = int(must(ch, ["cksum"], data, 120).split()[0]) == posix_cksum(data)
    else:
        ok = True
    if not ok:
        return "checksum differs in the guest"
    if must(ch, ["/bin/cat"], data, 120) != data:
        return "data differs on the way back"
    return "ok"


def check_exit(ch):
    got = call(ch, ["/bin/sh", "-c", "echo out; echo err >&2; exit 7"])
    return "ok" if got == (7, b"out\n", b"err\n") else "got %r" % (got,)


def check_signal(ch):
    script = 'trap "exit 42" TERM INT; echo up; while :; do sleep 0.05; done'
    ssh = isinstance(ch, SshChannel)
    command = ch.start(["/bin/sh", "-c", script], size=(24, 80) if ssh else None)
    try:
        got = command.read(after(LIMIT))
        if not got or not got[1].startswith(b"up"):
            return "got %r" % (got,)
        if ssh:
            command.write(b"\x03")
        else:
            command.signal(signal.SIGTERM)
        rc = finish(command, after(LIMIT))[0]
        return "exit code %s" % rc if rc != 42 else "ok (^C on a terminal)" if ssh else "ok"
    finally:
        command.close()


def check_terminal(ch, tools):
    if "stty" in tools:
        show = "stty size"
    elif "perl" in tools:
        show = """perl -e 'ioctl(STDIN,$^O eq "darwin"?0x40087468:0x5413,$b="\\0"x8);print join(" ",unpack("SS",$b)),"\\n"'"""
    else:
        return "no stty or perl in the guest"
    command = ch.start(["/bin/sh", "-c", "%s; read x; %s; [ -t 1 ] && exit 5" % (show, show)], size=(31, 97))
    try:
        out = b""
        while not re.search(rb"\b31 97\r?\n", out):
            got = command.read(after(LIMIT))
            if got is None:
                return "size: got %r" % out
            out += got[1]
        command.resize(42, 123)
        time.sleep(0.5)
        command.write(b"\n")
        rc, more, _ = finish(command, after(LIMIT))
        if not re.search(rb"\b42 123\r?\n", more):
            return "resize: got %r" % more
        return "ok" if rc == 5 else "not a terminal"
    finally:
        command.close()


def parallel(ch, count):
    bad = []

    def one():
        try:
            rc = call(ch, [TRUE], limit=LIMIT * 2)[0]
            if rc:
                bad.append("exit code %s" % rc)
        except (Failure, OSError, ValueError) as e:
            bad.append(str(e))
    threads = [threading.Thread(target=one) for _ in range(count)]
    start = time.perf_counter()
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    took = time.perf_counter() - start
    if bad:
        raise Failure("%d of %d failed: %s" % (len(bad), count, bad[0]))
    return took


def bench(ch, a, record):
    tools = must(ch, ["/bin/sh", "-c", "for t in %s; do command -v $t; done; true" % TOOLS])
    tools = {os.path.basename(t) for t in tools.decode().split()}
    rates = {}

    def exec_round(argv):
        def one():
            rc = call(ch, argv)[0]
            if rc:
                raise Failure("exit code %s" % rc)
        return one

    def echo_idle():
        echo = Echo(ch)
        try:
            return rounds(echo, a.rounds, a.seconds)
        finally:
            echo.close()

    def rate(key, measure):
        def one():
            got = throughput(measure, ch, a.seconds, a.most << 20)
            rates[key] = got["MB/s"]
            return got
        return one

    def loaded(to_guest):
        echo = Echo(ch)
        try:
            bulk = Bulk(ch, to_guest)
            try:
                got = {"echo": rounds(echo, a.rounds, a.seconds),
                       "ping": rounds(ch.ping or exec_round([TRUE]), a.rounds, a.seconds)}
            finally:
                moved = bulk.end()
            got["bulk MB/s"] = moved
            return got
        finally:
            echo.close()

    tests = [("connect", lambda: ch.connect_time() and rounds(ch.connect_time, a.rounds, a.seconds)),
             ("ping", lambda: ch.ping and rounds(ch.ping, a.rounds, a.seconds)),
             ("echo", echo_idle),
             ("true", lambda: rounds(exec_round([TRUE]), a.rounds, a.seconds)),
             ("sh", lambda: rounds(exec_round(["/bin/sh", "-c", ":"]), a.rounds, a.seconds))]
    tests += [("%dx true" % n, lambda n=n: rounds(lambda: parallel(ch, n), 5, a.seconds * 3)) for n in (1, 4, 16)]
    tests += [("to guest", rate("to", sink_time)), ("from guest", rate("from", source_time)),
              ("while to", lambda: loaded(True)), ("while from", lambda: loaded(False)),
              ("data", lambda: check_data(ch, tools, min(rates.values(), default=1))),
              ("stderr, exit code", lambda: check_exit(ch)), ("signal", lambda: check_signal(ch)),
              ("terminal, resize", lambda: check_terminal(ch, tools))]
    for name, test in tests:
        if a.only and name not in a.only:
            continue
        try:
            got = test()
        except (Failure, OSError, ValueError) as e:
            got = {"error": str(e) or repr(e)}
        record(ch.name, name, got)


def cells(name, got):
    """The table's rows for one result."""
    def ms(s):
        return "%.2f %.2f %.2f" % (s["min"], s["median"], s["p95"])
    if got is None:
        return [(name, "-")]
    if isinstance(got, str):
        return [(name, got if got.startswith("ok") else "FAILED")]
    if "error" in got:
        return [(name, "FAILED")]
    if "MB/s" in got:
        return [(name + ", MB/s", "%.3g" % got["MB/s"])]
    if "echo" in got:
        return [("echo " + name, ms(got["echo"])), ("ping " + name, ms(got["ping"])),
                ("bulk %s, MB/s" % name, "%.3g" % got["bulk MB/s"])]
    return [(name, ms(got))]


def table(results, names):
    rows = {}
    for channel, test, got in results:
        for label, text in cells(test, got):
            rows.setdefault(label, {})[channel] = text
    widths = [max(len(n), max((len(r.get(n, "")) for r in rows.values()), default=0)) for n in names]
    first = max([len(r) for r in rows] + [18])
    print("times in ms: min median p95")
    print("  ".join([" " * first] + [n.rjust(w) for n, w in zip(names, widths)]))
    for label, row in rows.items():
        print("  ".join([label.ljust(first)] + [row.get(n, "").rjust(w) for n, w in zip(names, widths)]))


def named(text, name):
    head, eq, rest = text.partition("=")
    return (head, rest) if eq and "/" not in head else (name, text)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--vsock", metavar="VMDIR")
    ap.add_argument("--port", type=int, default=uvmctl.AGENT_PORT)
    ap.add_argument("--unix", action="append", default=[], metavar="[NAME=]PATH")
    ap.add_argument("--stream", action="append", default=[], metavar="[NAME=]PATH")
    ap.add_argument("--ssh", metavar="[USER@]HOST[:PORT]")
    ap.add_argument("--ssh-vsock", metavar="VMDIR[:PORT]")
    ap.add_argument("--ssh-key")
    ap.add_argument("--ssh-option", action="append", default=[], help="an ssh -o option, or an argument starting with -")
    ap.add_argument("-n", "--rounds", type=int, default=100)
    ap.add_argument("--seconds", type=float, default=2, help="time for each measurement (about)")
    ap.add_argument("--most", type=int, default=512, metavar="MB", help="largest transfer")
    ap.add_argument("--only", type=lambda s: [t.strip() for t in s.split(",")], help="tests by their row names")
    ap.add_argument("--json", metavar="FILE")
    a = ap.parse_args()

    channels = []
    if a.vsock:
        channels.append(("vsock", lambda n: AgentChannel(n, lambda: uvmctl.VsockEndpoint(a.vsock, a.port))))
    for item in a.unix:
        name, path = named(item, "unix")
        channels.append((name, lambda n, path=path: AgentChannel(n, lambda: uvmctl.UnixEndpoint(path))))
    for item in a.stream:
        name, path = named(item, "stream")
        channels.append((name, lambda n, path=path: AgentChannel(n, lambda: uvmctl.StreamEndpoint(path))))
    options = ["-i", a.ssh_key, "-o", "IdentitiesOnly=yes"] if a.ssh_key else []
    for o in a.ssh_option:
        options += [o] if o.startswith("-") else ["-o", o]
    ways = []
    if a.ssh:
        host, colon, port = a.ssh.rpartition(":")
        ways.append(("ssh", host if colon else port, int(port) if colon else 22, None))
    if a.ssh_vsock:
        vmdir, colon, port = a.ssh_vsock.rpartition(":")
        vmdir, port = (vmdir, port) if colon and port.isdigit() else (a.ssh_vsock, "22")
        tool = os.path.join(os.path.dirname(os.path.abspath(__file__)), "uvmctl.py")
        proxy = [sys.executable, tool, "--vsock", os.path.abspath(vmdir), "proxy", port]
        ways.append(("ssh/vsock", "root@vm", int(port), proxy))
    for name, target, port, proxy in ways:
        for suffix, master in (("", False), ("+cm", True)):
            channels.append((name + suffix, lambda n, t=target, p=port, x=proxy, m=master: SshChannel(n, t, p, options, x, m)))
    if not channels:
        ap.error("name at least one channel")

    results = []
    log = open(a.json, "a") if a.json else None

    def record(channel, test, got):
        results.append((channel, test, got))
        if log:
            log.write(json.dumps({"channel": channel, "test": test, "result": got}) + "\n")
            log.flush()
        if isinstance(got, dict) and "error" in got or isinstance(got, str) and not got.startswith("ok"):
            print("%s: %s: %s" % (channel, test, got if isinstance(got, str) else got["error"]), file=sys.stderr)

    for name, make in channels:
        try:
            ch = make(name)
        except (Failure, OSError) as e:
            record(name, "open", {"error": str(e)})
            continue
        try:
            bench(ch, a, record)
            skipped = getattr(getattr(ch, "ep", None), "skipped", 0)
            if skipped:
                record(name, "stream", "%d bytes on the stream were not the agent's" % skipped)
        except (Failure, OSError, ValueError) as e:
            record(name, "open", {"error": str(e)})
        finally:
            ch.close()
    table(results, [n for n, _ in channels])
    if any(name.startswith("ssh") for name, _ in channels):
        print("ssh numbers include starting an ssh process on the host for each command")
    bad = [r for r in results if isinstance(r[2], dict) and "error" in r[2] or isinstance(r[2], str) and not r[2].startswith("ok")]
    return 1 if bad else 0


if __name__ == "__main__":
    code = main()
    sys.stdout.flush()
    os._exit(code)
