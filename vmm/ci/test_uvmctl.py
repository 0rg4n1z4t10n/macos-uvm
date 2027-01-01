#!/usr/bin/env python3
"""Tests for uvmctl.py and chanbench.py.

  test_uvmctl.py [-v] [TEST...]                 against the fake agent below
  UVM_AGENT="PATH agent" test_uvmctl.py ...     the same tests against the C agent
                                                (run as $UVM_AGENT --unix PATH, or
                                                --mux DEVICE)
"""
import fcntl, json, os, pty, select, shlex, shutil, signal, socket, stat, struct, subprocess
import sys, tempfile, termios, threading, time, unittest
from concurrent.futures import ThreadPoolExecutor

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)
import uvmctl

TOOL = [sys.executable, os.path.join(here, "uvmctl.py")]
REAL = shlex.split(os.environ.get("UVM_AGENT", ""))
MAGIC = uvmctl.MUX_MAGIC
KEEP = []


class FakeAgent:
    """Speaks the agent's protocol with its own parser. chaos makes it misbehave."""

    def __init__(self, chaos=None):
        self.chaos = chaos

    def serve(self, recv, send):
        got = recv()
        if not got or got[0] != 1:
            return send(8, b"expected a request frame")
        if self.chaos == "mute":
            return time.sleep(30)
        if self.chaos == "close":
            return
        if self.chaos == "garbage":
            return send(99, b"SSH-2.0")
        r = json.loads(got[1])
        if r["op"] == "ping":
            return send(10, json.dumps({"version": 1, "osVersion": "fake", "hostname": "fake"}).encode())
        if r["op"] == "shutdown":
            return send(10, b"{}")
        if r["op"] != "exec":
            return send(8, b"unknown operation")
        argv = r["argv"] or ["/bin/sh"]
        path = shutil.which(argv[0])
        if not path:
            send(8, b"command not found: " + argv[0].encode())
            return send(6, b'{"status":127}')
        env = dict(os.environ, **r["env"])
        cwd = r.get("cwd") or "/"
        if r["tty"]:
            master, slave = pty.openpty()
            fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", r["rows"], r["cols"], 0, 0))
            take = lambda: fcntl.ioctl(0, termios.TIOCSCTTY, 0)
            p = subprocess.Popen(argv, executable=path, stdin=slave, stdout=slave, stderr=slave, env=env, cwd=cwd,
                                 start_new_session=True, preexec_fn=take)
            os.close(slave)
            fin, outs = master, [(master, 4)]
        else:
            p = subprocess.Popen(argv, executable=path, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                 stderr=subprocess.PIPE, env=env, cwd=cwd, start_new_session=True)
            fin, outs = p.stdin.fileno(), [(p.stdout.fileno(), 4), (p.stderr.fileno(), 5)]

        def pump(fd, kind):
            while True:
                try:
                    data = os.read(fd, 16384)
                except OSError:
                    return
                if not data:
                    return
                if self.chaos == "die":
                    send(kind, data)
                    return send(None, None)
                try:
                    send(kind, data)
                except OSError:
                    return

        over, gone = [], threading.Lock()

        def control():
            closed = False
            while True:
                try:
                    got = recv()
                except OSError:
                    got = None
                if not got:
                    break
                kind, payload = got
                if over:
                    break
                try:
                    if kind == 2 and not closed:
                        view = memoryview(payload)
                        while view and not over:
                            if select.select([], [fin], [], 0.1)[1]:
                                with gone:
                                    view = view[0 if over else os.write(fin, view[:4096]):]
                    elif kind == 3 and r["tty"]:
                        os.write(fin, b"\x04")
                    elif kind == 3 and not closed:
                        closed = True
                        p.stdin.close()
                    elif kind == 7:
                        z = json.loads(payload)
                        fcntl.ioctl(fin, termios.TIOCSWINSZ, struct.pack("HHHH", z["rows"], z["cols"], 0, 0))
                    elif kind == 9:
                        os.killpg(p.pid, json.loads(payload)["signal"])
                except OSError:
                    pass
            try:
                if not over:
                    os.killpg(p.pid, signal.SIGHUP)
            except OSError:
                pass

        threads = [threading.Thread(target=pump, args=o, daemon=True) for o in outs]
        for t in threads + [threading.Thread(target=control, daemon=True)]:
            t.start()
        rc = p.wait()
        for t in threads:
            t.join(5)
        send(6, json.dumps({"status": rc if rc >= 0 else 128 - rc}).encode())
        with gone:
            over.append(True)
            if r["tty"]:
                os.close(fin)
            else:
                for f in (p.stdin, p.stdout, p.stderr):
                    try:
                        f.close()
                    except OSError:
                        pass


def exactly(sock, n):
    data = b""
    while len(data) < n:
        more = sock.recv(n - len(data))
        if not more:
            return None
        data += more
    return data


def serve_socket(agent, s):
    lock = threading.Lock()

    def recv():
        head = exactly(s, 5)
        return head and (head[0], exactly(s, struct.unpack(">I", head[1:])[0]) or b"")

    def send(kind, payload):
        if kind is None:
            return s.shutdown(socket.SHUT_RDWR)
        with lock:
            s.sendall(struct.pack(">BI", kind, len(payload)) + payload)
    try:
        agent.serve(recv, send)
        s.shutdown(socket.SHUT_RDWR)
    except OSError:
        pass
    s.close()


class Unix:
    """The fake agent (or UVM_AGENT behind a relay) on a Unix socket; with vsock, behind the
    VMM's connect line."""

    def __init__(self, path, agent, vsock=False, port=7070):
        self.agent, self.vsock, self.port = agent, vsock, port
        self.sock = socket.socket(socket.AF_UNIX)
        self.sock.bind(path)
        self.sock.listen(64)
        threading.Thread(target=self.loop, daemon=True).start()

    def loop(self):
        while True:
            try:
                s, _ = self.sock.accept()
            except OSError:
                return
            threading.Thread(target=self.one, args=(s,), daemon=True).start()

    def one(self, s):
        if self.vsock:
            line = s.recv(18)
            if line != b"%08x.%08x\n" % (3, self.port):
                return s.close()
        if isinstance(self.agent, str):
            t = socket.socket(socket.AF_UNIX)
            t.connect(self.agent)
            relay(s, t)
            s.close()
            t.close()
        else:
            serve_socket(self.agent, s)

    def close(self):
        self.sock.shutdown(socket.SHUT_RDWR)
        self.sock.close()


def relay(a, b):
    def one(x, y):
        try:
            while True:
                d = x.recv(65536)
                if not d:
                    break
                y.sendall(d)
            y.shutdown(socket.SHUT_WR)
        except OSError:
            pass
    t = threading.Thread(target=one, args=(a, b), daemon=True)
    t.start()
    one(b, a)
    a.shutdown(socket.SHUT_RD)
    t.join()


def serve_mux(agent, rfd, wfd):
    import queue
    lock = threading.Lock()
    streams = {}
    size = {}
    buf = b""

    def send_on(ident):
        def send(kind, payload):
            if kind is None:
                os.close(wfd)
                return
            for i in range(0, len(payload) or 1, 4096):
                part = payload[i:i + 4096]
                data = memoryview(MAGIC + struct.pack(">IBI", ident, kind, len(part)) + part)
                with lock:
                    while data:
                        try:
                            data = data[os.write(wfd, data):]
                        except BlockingIOError:
                            select.select([], [wfd], [])
        return send

    def one(ident, q):
        send = send_on(ident)

        def recv():
            got = q.get()
            if got and got[0] == 2:
                size[ident] -= len(got[1])
                send(11, struct.pack(">I", len(got[1])))
            return got
        try:
            agent.serve(recv, send)
            send(12, b"")
        except OSError:
            pass
        q.put(None)
        streams.pop(ident, None)

    send_on(0)(10, b'{"event":"ready"}')
    while True:
        select.select([rfd], [], [])
        try:
            data = os.read(rfd, 65536)
        except OSError:
            return
        if not data:
            return
        buf += data
        while True:
            at = buf.find(MAGIC)
            if at < 0:
                buf = buf[-1:]
                break
            buf = buf[at:]
            if len(buf) < 11:
                break
            ident, kind, n = struct.unpack(">IBI", buf[2:11])
            if len(buf) < 11 + n:
                break
            if kind == 12:
                for i, q in list(streams.items()):
                    if ident in (0, i):
                        q.put(None)
                if not ident:
                    send_on(0)(12, b"")
            elif kind == 1:
                q = streams[ident] = queue.Queue()
                size[ident] = 0
                threading.Thread(target=one, args=(ident, q), daemon=True).start()
            if ident in streams and kind != 12:
                if kind == 2:
                    size[ident] += n
                    assert size[ident] <= 256 << 10, "window exceeded"
                streams[ident].put((kind, buf[11:11 + n]))
            buf = buf[11 + n:]


class Base(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="uvmt", dir="/tmp")
        os.mkdir(self.dir + "/vsock")
        self.addCleanup(shutil.rmtree, self.dir, True)

    def tool(self, *args, input=None, timeout=60, transport=None, **kw):
        kw.setdefault("stdin", None if input is not None else subprocess.DEVNULL)
        return subprocess.run(TOOL + (transport or self.transport) + list(args), input=input, stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE, timeout=timeout, **{k: v for k, v in kw.items() if v is not None})

    def agent_process(self, *args):
        p = subprocess.Popen(REAL + list(args), stdin=subprocess.DEVNULL)
        self.addCleanup(p.wait)
        self.addCleanup(p.kill)
        return p

    def start_vsock(self, chaos=None):
        agent = FakeAgent(chaos)
        if REAL and not chaos:
            agent = self.dir + "/agent"
            self.agent_process("--unix", agent)
            uvmctl.wait_ping(uvmctl.UnixEndpoint(agent), 10)
        server = Unix(self.dir + "/vsock/connect", agent, vsock=True)
        self.addCleanup(server.close)
        return agent


class Operations:
    def test_ping(self):
        r = self.tool("ping", "-n", "3")
        self.assertEqual(r.returncode, 0, r.stderr)
        lines = r.stdout.splitlines()
        self.assertEqual(len(lines), 3)
        self.assertEqual(json.loads(lines[0].rsplit(b" ", 2)[0])["version"], 1)

    def test_shutdown(self):
        r = self.tool("shutdown")
        self.assertEqual((r.returncode, r.stdout, r.stderr), (0, b"", b""))

    def test_streams_and_status(self):
        r = self.tool("exec", "-e", "A=b c", "-w", "/usr", "--", "/bin/sh", "-c", 'echo "$A"; pwd; echo bad >&2; exit 7')
        self.assertEqual((r.returncode, r.stdout, r.stderr), (7, b"b c\n/usr\n", b"bad\n"))

    def test_arguments_unchanged(self):
        r = self.tool("exec", "--", "printf", "[%s]", "a  b", "$HOME", "--", "", "é'\"")
        self.assertEqual(r.stdout.decode(), "[a  b][$HOME][--][][é'\"]")

    def test_stdin(self):
        data = os.urandom(300000)
        r = self.tool("exec", "-i", "--", "cat", input=data)
        self.assertEqual((r.returncode, r.stdout == data), (0, True))

    def test_no_stdin(self):
        self.assertEqual(self.tool("exec", "--", "cat").returncode, 0)

    def test_not_found(self):
        r = self.tool("exec", "--", "no-such-command-here")
        self.assertEqual(r.returncode, 127)
        self.assertIn(b"uvmctl: ", r.stderr)

    def test_killed_by_signal(self):
        self.assertEqual(self.tool("exec", "--", "/bin/sh", "-c", "kill -9 $$").returncode, 137)

    def test_signal_forwarded(self):
        p = subprocess.Popen(TOOL + self.transport + ["exec", "--", "/bin/sh", "-c",
                             'trap "echo got; exit 42" TERM; echo up; while :; do sleep 0.05; done'],
                             stdin=subprocess.DEVNULL, stdout=subprocess.PIPE)
        self.assertEqual(p.stdout.readline(), b"up\n")
        p.send_signal(signal.SIGTERM)
        out, _ = p.communicate(timeout=20)
        self.assertEqual((out, p.returncode), (b"got\n", 42))

    def test_timeout(self):
        start = time.time()
        r = self.tool("exec", "--timeout", "1", "--", "sleep", "30")
        self.assertEqual(r.returncode, 124)
        self.assertLess(time.time() - start, 5)

    def test_leaving_stops_the_command(self):
        mark = "31.%06d" % (os.getpid() % 1000000)
        self.tool("exec", "--timeout", "1", "--", "sleep", mark)
        for i in range(50):
            if subprocess.run(["pgrep", "-f", "^sleep " + mark], stdout=subprocess.DEVNULL).returncode:
                return
            time.sleep(0.1)
        self.fail("the command still runs")

    def test_quiet_command_outlives_keepalive(self):
        r = self.tool("exec", "--keepalive", "0.3", "--", "/bin/sh", "-c", "sleep 1.5; echo done")
        self.assertEqual((r.returncode, r.stdout), (0, b"done\n"))

    def test_put_get(self):
        data = os.urandom(200001)
        name = self.dir + "/local file"
        with open(name, "wb") as f:
            f.write(data)
        os.chmod(name, 0o750)
        remote = self.dir + "/remote $file"
        r = self.tool("put", name, remote)
        self.assertEqual(r.returncode, 0, r.stderr)
        with open(remote, "rb") as f:
            self.assertEqual(f.read(), data)
        self.assertEqual(stat.S_IMODE(os.stat(remote).st_mode), 0o750)
        r = self.tool("get", remote, self.dir + "/back")
        self.assertEqual(r.returncode, 0, r.stderr)
        with open(self.dir + "/back", "rb") as f:
            self.assertEqual(f.read(), data)
        r = self.tool("put", "-", self.dir + "/nodir/x", input=b"x")
        self.assertNotIn(r.returncode, (0, 124))
        r = self.tool("get", self.dir + "/missing", self.dir + "/m")
        self.assertNotIn(r.returncode, (0, 124))
        self.assertTrue(r.stderr)
        self.assertFalse([n for n in os.listdir(self.dir) if n.startswith("m")])

    def test_put_empty(self):
        r = self.tool("put", "-", self.dir + "/empty", input=b"")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(os.path.getsize(self.dir + "/empty"), 0)

    def test_terminal(self):
        master, slave = pty.openpty()
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 33, 101, 0, 0))
        before = termios.tcgetattr(slave)
        script = 'stty size; read a; echo "read $a"; stty size; exec cat'
        p = subprocess.Popen(TOOL + self.transport + ["exec", "-it", "--", "/bin/sh", "-c", script], stdin=slave,
                             stdout=slave, stderr=slave, start_new_session=True,
                             preexec_fn=lambda: fcntl.ioctl(0, termios.TIOCSCTTY, 0))
        out = b""

        def until(text, seconds=20):
            nonlocal out
            end = time.time() + seconds
            while text not in out:
                if not select.select([master], [], [], max(0, end - time.time()))[0]:
                    self.fail("no %r in %r" % (text, out))
                out += os.read(master, 4096)
        until(b"33 101")
        fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", 44, 111, 0, 0))
        time.sleep(0.5)
        os.write(master, b"hello\r")
        until(b"read hello")
        until(b"44 111")
        os.write(master, b"\x03")
        self.assertEqual(p.wait(20), 130)
        self.assertEqual(termios.tcgetattr(slave), before)
        os.close(master)
        os.close(slave)

    def test_library_parallel(self):
        ep = self.open()
        self.addCleanup(ep.close)
        results = {}

        def one(i):
            data = os.urandom(20000 + i * 7919)
            out = bytearray()
            rc = uvmctl.run(ep, ["/bin/sh", "-c", "cat; exit %d" % i], stdin=data, stdout=out.extend, timeout=60)
            results[i] = rc == i and bytes(out) == data
        threads = [threading.Thread(target=one, args=(i,)) for i in range(32)]
        for t in threads:
            t.start()
        for t in threads:
            t.join(60)
        self.assertEqual(sorted(results), list(range(32)))
        self.assertTrue(all(results.values()), results)

    def test_library_no_leaks(self):
        ep = self.open()
        self.addCleanup(ep.close)
        uvmctl.ping(ep)
        fds = len(os.listdir("/dev/fd"))
        for i in range(200):
            self.assertEqual(uvmctl.run(ep, ["true"]), 0)
        for i in range(20):
            if len(os.listdir("/dev/fd")) <= fds + 1:
                break
            time.sleep(0.1)
        self.assertLessEqual(len(os.listdir("/dev/fd")), fds + 1)
        self.assertEqual(getattr(ep, "conns", {}), {})


class TestVsock(Operations, Base):
    def setUp(self):
        super().setUp()
        self.start_vsock()
        self.transport = ["--vsock", self.dir]

    def open(self):
        return uvmctl.VsockEndpoint(self.dir)

    def test_proxy(self):
        r = self.tool("proxy", "7070", input=uvmctl.frame(1, uvmctl.request("ping")))
        self.assertEqual((r.returncode, r.stdout[0]), (0, 10))
        r = self.tool("proxy", "22", input=b"SSH-2.0-x\r\n")
        self.assertEqual(r.returncode, 255)


class TestUnix(Base):
    def test_ping(self):
        self.start_vsock()
        path = self.dir + "/agent"
        if not REAL:
            self.addCleanup(Unix(path, FakeAgent()).close)
        self.assertEqual(self.tool("ping", transport=["--unix", path]).returncode, 0)


class MuxBase(Operations):
    def test_library_noise(self):
        ep = self.open()
        self.addCleanup(ep.close)
        uvmctl.ping(ep)
        self.inject(b"kernel: message\r\n" + MAGIC[:1] + MAGIC + b"\xff" * 9)
        self.assertEqual(uvmctl.ping(ep)["version"], 1)
        self.assertGreater(ep.skipped, 0)

    def test_library_partial_frame(self):
        ep = self.open()
        self.addCleanup(ep.close)
        uvmctl.ping(ep)
        self.inject(MAGIC + struct.pack(">IBI", 5, 4, 60000) + b"lost")
        self.assertEqual(uvmctl.wait_ping(ep, 15, attempt=4)["version"], 1)


    def test_library_client_died_in_a_frame(self):
        for left_behind in (4000, 60000):
            ep = self.open()
            uvmctl.ping(ep)
            ep.send(77, uvmctl.frame(1, uvmctl.exec_request(["cat"])), None)
            uvmctl.write_all(ep.wfd, MAGIC + struct.pack(">IBI", 77, 2, left_behind) + b"cut off")
            ep.close()
            ep = self.open()
            self.assertEqual(uvmctl.wait_ping(ep, 20, attempt=5)["version"], 1)
            ep.close()

    def test_library_flow_control(self):
        """A command that doesn't read its input doesn't hold up others."""
        ep = self.open()
        self.addCleanup(ep.close)
        script = 'echo up; read x; sleep 1.5; cat > /dev/null; exit 3'
        got = []
        slow = threading.Thread(target=lambda: got.append(uvmctl.run(ep, ["/bin/sh", "-c", script],
                                                                    stdin=b"\n" * (3 << 20), timeout=60)))
        slow.start()
        time.sleep(0.5)
        start = time.time()
        uvmctl.ping(ep)
        self.assertLess(time.time() - start, 1)
        slow.join(60)
        self.assertEqual(got, [3])

    def test_library_guest_restarts(self):
        ep = self.open()
        self.addCleanup(ep.close)
        failure = []

        def one():
            try:
                uvmctl.run(ep, ["sleep", "20"])
            except uvmctl.Failure as e:
                failure.append(str(e))
        t = threading.Thread(target=one)
        t.start()
        time.sleep(0.5)
        self.inject(MAGIC + struct.pack(">IBI", 0, 10, 17) + b'{"event":"ready"}')
        t.join(5)
        self.assertEqual(failure, ["the agent opened the stream again"])
        self.assertEqual(uvmctl.run(ep, ["true"]), 0)

    def test_library_lost_bytes(self):
        """A stream that loses data must not pass for a good copy."""
        ep = self.open()
        self.addCleanup(ep.close)
        name = self.dir + "/big"
        with open(name, "wb") as f:
            f.write(os.urandom(300000))
        real, count = ep.read, [0]

        def lossy(deadline):
            data = real(deadline)
            count[0] += len(data or b"")
            if data and count[0] > 100000 and not ep.lost:
                ep.lost = True
                return data[:100] + data[4000:]
            return data
        ep.lost = False
        ep.read = lossy
        got = bytearray()
        if REAL:
            with self.assertRaises(uvmctl.Failure):
                uvmctl.get(ep, name, got.extend, timeout=10)
        else:
            uvmctl.run(ep, ["cat", name], stdout=got.extend, timeout=10)
            self.assertGreater(ep.skipped, 0)

    def test_wait_ready(self):
        p = subprocess.Popen(TOOL + self.transport + ["wait-ready", "--timeout", "15"], stdout=subprocess.PIPE)
        time.sleep(0.5)
        try:
            self.inject(MAGIC + struct.pack(">IBI", 0, 10, 17) + b'{"event":"ready"}')
        except BrokenPipeError:
            pass
        out, _ = p.communicate(timeout=20)
        self.assertEqual(json.loads(out)["guest"]["event"], "ready")


class TestMuxSocket(MuxBase, Base):
    """Like the virtio console: the VMM's Unix socket for one client at a time."""

    def setUp(self):
        super().setUp()
        self.path = self.dir + "/console"
        self.transport = ["--stream", self.path]
        listener = socket.socket(socket.AF_UNIX)
        listener.bind(self.path)
        listener.listen(4)
        self.addCleanup(hang_up, listener)
        if REAL:
            self.guest = pty_agent(self)
            threading.Thread(target=self.down, daemon=True).start()
        threading.Thread(target=self.loop, args=(listener,), daemon=True).start()

    def loop(self, listener):
        clients = []
        while True:
            try:
                self.client, _ = listener.accept()
            except OSError:
                return KEEP.append(clients)
            clients.append(self.client)
            if REAL:
                while True:
                    try:
                        d = self.client.recv(65536)
                    except OSError:
                        break
                    if not d:
                        break
                    uvmctl.write_all(self.guest, d)
            else:
                threading.Thread(target=serve_mux, args=(FakeAgent(), self.client.fileno(), self.client.fileno()),
                                 daemon=True).start()

    def down(self):
        while True:
            data = os.read(self.guest, 65536)
            try:
                self.client.sendall(data)
            except (AttributeError, OSError):
                pass

    def inject(self, data):
        for i in range(100):
            if hasattr(self, "client"):
                break
            time.sleep(0.02)
        self.client.sendall(data)

    def open(self):
        return uvmctl.StreamEndpoint(self.path)


def hang_up(listener):
    """Ends an accept in another thread, too."""
    listener.shutdown(socket.SHUT_RDWR)
    listener.close()


def pty_agent(test):
    # The descriptors stay open: a relay thread left over from one test must not
    # find its number in use by the next.
    master, slave = pty.openpty()
    uvmctl.tty.setraw(slave)
    test.agent_process("--mux", os.ttyname(slave))
    time.sleep(0.3)
    return master


class TestMuxFifoLog(MuxBase, Base):
    """Like the serial port: a FIFO to write, a growing log to read."""

    def setUp(self):
        super().setUp()
        self.fifo, self.log = self.dir + "/in", self.dir + "/log"
        os.mkfifo(self.fifo)
        self.out = os.open(self.log, os.O_WRONLY | os.O_CREAT | os.O_APPEND)
        os.write(self.out, b"old output\n" + MAGIC + b"\0\0\0\1\4\0\0\0\3old")
        rfd = os.open(self.fifo, os.O_RDWR)
        self.transport = ["--stream", self.fifo + "," + self.log]
        if REAL:
            master = pty_agent(self)
            threading.Thread(target=copy, args=(rfd, master), daemon=True).start()
            threading.Thread(target=copy, args=(master, self.out), daemon=True).start()
        else:
            threading.Thread(target=serve_mux, args=(FakeAgent(), rfd, self.out), daemon=True).start()

    def inject(self, data):
        os.write(self.out, data)

    def open(self):
        return uvmctl.StreamEndpoint(self.fifo + "," + self.log)


@unittest.skipUnless(REAL, "the guest's end is only in the C agent")
class TestLine(Operations, Base):
    """A VM without vsock: the agent's stream goes through a disk's file, and --vsock finds it."""

    def setUp(self):
        super().setUp()
        self.path = self.dir + "/vsock/line"
        self.transport = ["--vsock", self.dir]
        uvmctl.DiskLine.make(self.path)
        self.agent = self.agent_process("--mux", self.path)

    def open(self):
        return uvmctl.StreamEndpoint(self.path)

    test_library_flow_control = MuxBase.test_library_flow_control

    def test_library_client_died_in_a_frame(self):
        for left_behind in (4000, 60000):
            ep = self.open()
            uvmctl.ping(ep)
            ep.line.write(MAGIC + struct.pack(">IBI", 77, 2, left_behind) + b"cut off")
            ep.close()
            ep = self.open()
            self.assertEqual(uvmctl.wait_ping(ep, 20, attempt=5)["version"], 1)
            ep.close()

    def test_ready_before_the_vm(self):
        for left in (False, True):      # a line of a VM before may still be there
            self.agent.kill()
            self.agent.wait()
            if not left:
                os.unlink(self.path)
            p = subprocess.Popen(TOOL + self.transport + ["wait-ready", "--timeout", "15", "--", "/bin/echo"], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            time.sleep(0.7)
            uvmctl.DiskLine.make(self.path)
            time.sleep(0.7)
            self.agent = self.agent_process("--mux", self.path)
            out, err = p.communicate(timeout=20)
            ready, first = map(json.loads, out.splitlines())
            self.assertEqual((ready["guest"]["event"], first["status"], err), ("ready", 0, b""))
            self.assertEqual(ready["guest"]["pid"], self.agent.pid)

    def test_agent_restarts(self):
        for n in range(3):
            self.assertEqual(self.tool("exec", "--", "echo", "x" * 5000).stdout, b"x" * 5000 + b"\n")
            self.agent.kill()
            self.agent.wait()
            self.agent = self.agent_process("--mux", self.path)
        self.assertEqual(self.tool("--wait", "10", "ping").returncode, 0)

    def test_library_whole_ring(self):
        """More than the rings hold, both ways at once, by a reader that is late."""
        ep = self.open()
        self.addCleanup(ep.close)
        data, got = os.urandom(3 << 20), bytearray()

        def late(some):
            if not got:
                time.sleep(0.5)
            got.extend(some)
        self.assertEqual(uvmctl.run(ep, ["cat"], stdin=data, stdout=late, timeout=50), 0)
        self.assertEqual(bytes(got), data)

    def test_one_at_a_time(self):
        t = [threading.Thread(target=lambda: self.assertEqual(self.tool("exec", "--", "sleep", "0.3").returncode, 0)) for _ in range(4)]
        start = time.time()
        [x.start() for x in t]
        [x.join() for x in t]
        self.assertGreater(time.time() - start, 1.2)


def copy(r, w):
    try:
        while True:
            uvmctl.write_all(w, os.read(r, 65536))
    except (OSError, uvmctl.Failure):
        pass


@unittest.skipUnless(REAL and shutil.which("cc"), "needs UVM_AGENT and a C compiler")
class TestBridge(Operations, Base):
    """The same guest behind the sockets of one with vsock: uvm-start's tools/uvm-line.h."""

    @classmethod
    def setUpClass(cls):
        super().setUpClass()
        cls.build = tempfile.mkdtemp()
        cls.addClassCleanup(shutil.rmtree, cls.build)
        with open(cls.build + "/main.c", "w") as f:
            f.write('#include "uvm-line.h"\nint main(int c, char **v) { return c == 2 ? line_make(v[1]) : line_serve(v[1], atoi(v[2])); }\n')
        cls.bridge = cls.build + "/bridge"
        subprocess.run(["cc", "-Wall", "-Wextra", "-Werror", "-O2", "-D_GNU_SOURCE", *shlex.split(os.environ.get("BRIDGE_CFLAGS", "")),
                        "-I", os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"), "-o", cls.bridge, cls.build + "/main.c"], check=True)

    def setUp(self):
        super().setUp()
        self.transport = ["--vsock", self.dir]
        self.folder = self.dir + "/vsock"
        subprocess.run([self.bridge, self.folder], check=True)
        self.vmm = subprocess.Popen(["sleep", "600"])
        self.addCleanup(self.vmm.wait)
        self.addCleanup(self.vmm.kill)
        self.ready = socket.socket(socket.AF_UNIX)
        self.addCleanup(self.ready.close)
        self.ready.bind(self.folder + "/00000002.00001b9f")
        self.ready.listen(8)
        self.ready.settimeout(10)
        self.serving = subprocess.Popen([self.bridge, self.folder, str(self.vmm.pid)])
        self.addCleanup(self.serving.wait)
        self.addCleanup(self.serving.kill)
        self.agent = self.agent_process("--mux", self.folder + "/line.img")
        self.assertEqual(self.said()["pid"], self.agent.pid)

    def said(self):
        s, _ = self.ready.accept()
        with s, s.makefile("rb") as f:
            line = json.loads(f.readline())
        self.assertEqual(line["event"], "ready")
        return line

    def open(self):
        return uvmctl.VsockEndpoint(self.dir)

    def test_agent_restarts(self):
        for n in range(3):
            self.assertEqual(self.tool("exec", "--", "echo", "x" * 5000).stdout, b"x" * 5000 + b"\n")
            self.agent.kill()
            self.agent.wait()
            self.agent = self.agent_process("--mux", self.folder + "/line.img")
            self.assertEqual(self.said()["pid"], self.agent.pid)
        self.assertEqual(self.tool("--wait", "10", "ping").returncode, 0)

    def test_ends_with_the_vmm(self):
        self.vmm.kill()
        self.vmm.wait()
        self.assertEqual(self.serving.wait(5), 0)
        self.assertFalse(os.path.exists(self.folder + "/connect"))

    def test_other_ports_are_closed(self):
        with socket.socket(socket.AF_UNIX) as s:
            s.connect(self.folder + "/connect")
            s.settimeout(5)
            s.sendall(b"00000003.00000050\n")
            self.assertEqual(s.recv(1), b"")

    def test_much_both_ways_at_once(self):
        data = os.urandom(6 << 20)
        with ThreadPoolExecutor(4) as pool:
            for r in pool.map(lambda _: self.tool("exec", "-i", "--", "cat", input=data), range(4)):
                self.assertTrue(r.returncode == 0 and r.stdout == data)

    def test_a_reader_that_stops_holds_nobody_up(self):
        p = subprocess.Popen(TOOL + self.transport + ["exec", "--", "head", "-c", "20000000", "/dev/zero"], stdout=subprocess.PIPE)
        self.assertEqual(p.stdout.read(1), b"\0")
        time.sleep(0.5)
        self.assertEqual(self.tool("exec", "--", "echo", "still here").stdout, b"still here\n")
        self.assertEqual(len(p.stdout.read()), 19999999)
        self.assertEqual(p.wait(10), 0)


class TestFailures(Base):
    def check(self, *args, code=255, within=8, transport=None):
        start = time.time()
        r = self.tool(*args, transport=transport or ["--vsock", self.dir])
        self.assertEqual(r.returncode, code, r)
        self.assertLess(time.time() - start, within)
        self.assertEqual(r.stderr.count(b"\n"), 1, r.stderr)
        return r.stderr

    def test_no_vm(self):
        for cmd in (["ping"], ["exec", "--", "true"], ["put", "-", "/x"], ["proxy", "22"]):
            self.assertIn(b"cannot connect", self.check(*cmd))
        self.assertIn(b"cannot connect", self.check("--wait", "0.5", "ping"))
        self.assertIn(b"cannot open", self.check("ping", transport=["--stream", self.dir + "/none"]))

    def test_stale_socket(self):
        s = socket.socket(socket.AF_UNIX)
        s.bind(self.dir + "/vsock/connect")
        s.close()
        self.assertIn(b"refused", self.check("ping"))

    def test_nobody_listening(self):
        self.start_vsock("close")
        self.assertIn(b"nobody is listening", self.check("ping"))
        self.assertIn(b"nobody is listening", self.check("exec", "--", "true"))

    def test_mute(self):
        self.start_vsock("mute")
        self.check("ping", code=124)
        self.check("--wait", "1", "exec", "--", "true", code=124)
        self.check("exec", "--keepalive", "0.2", "--", "true", within=20)

    def test_garbage(self):
        self.start_vsock("garbage")
        self.assertIn(b"not the agent's protocol", self.check("ping"))
        self.assertIn(b"not the agent's protocol", self.check("exec", "--", "true"))

    def test_agent_dies(self):
        self.start_vsock("die")
        self.assertIn(b"closed before the command finished", self.check("exec", "--", "/bin/sh", "-c", "echo x; sleep 9"))

    def test_stream_wrong_magic(self):
        a, b = os.pipe()
        with open(self.dir + "/noise", "wb"):
            pass
        os.mkfifo(self.dir + "/fifo")
        fd = os.open(self.dir + "/fifo", os.O_RDWR)
        stop = threading.Event()

        def noise():
            with open(self.dir + "/noise", "ab", 0) as f:
                while not stop.wait(0.01):
                    f.write(b"\xfe\xc0" + os.urandom(100))
        threading.Thread(target=noise, daemon=True).start()
        self.check("ping", code=124, transport=["--stream", self.dir + "/fifo," + self.dir + "/noise"])
        stop.set()
        for x in (a, b, fd):
            os.close(x)

    def test_wait_while_the_console_is_taken(self):
        path = self.dir + "/console"
        listener = socket.socket(socket.AF_UNIX)
        listener.bind(path)
        listener.listen(4)
        self.addCleanup(hang_up, listener)

        def loop():
            for i in range(4):
                s, _ = listener.accept()
                if i < 3:
                    s.close()
            KEEP.append(s)
            serve_mux(FakeAgent(), s.fileno(), s.fileno())
        threading.Thread(target=loop, daemon=True).start()
        self.check("ping", transport=["--stream", path])
        self.assertEqual(self.tool("--wait", "5", "ping", transport=["--stream", path]).returncode, 0)

    def test_wait_for_late_agent(self):
        def later():
            time.sleep(1)
            self.start_vsock()
        t = threading.Thread(target=later)
        t.start()
        r = self.tool("--wait", "15", "exec", "--", "echo", "hi", transport=["--vsock", self.dir])
        t.join()
        self.assertEqual((r.returncode, r.stdout), (0, b"hi\n"))

    def test_real_agent_killed(self):
        if not REAL:
            self.skipTest("needs UVM_AGENT")
        path = self.dir + "/agent"
        p = self.agent_process("--unix", path)
        c = subprocess.Popen(TOOL + ["--wait", "5", "--unix", path, "exec", "--", "/bin/sh", "-c", "echo up; sleep 30"],
                             stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.assertEqual(c.stdout.readline(), b"up\n")
        p.kill()
        self.assertIn(b"closed before", c.communicate(timeout=10)[1])
        self.assertEqual(c.returncode, 255)


class TestReady(Base):
    PORT = 7071

    def start(self, *args):
        p = subprocess.Popen(TOOL + ["--vsock", self.dir, "wait-ready", "--ready-port", str(self.PORT)] + list(args),
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.path = self.dir + "/vsock/00000002.%08x" % self.PORT
        for i in range(200):
            if os.path.exists(self.path):
                break
            time.sleep(0.02)
        return p

    def say(self, data, path=None):
        end = time.time() + 5
        while True:
            s = socket.socket(socket.AF_UNIX)
            try:
                s.connect(path or self.path)
                break
            except OSError:
                s.close()
                if time.time() > end:
                    raise
                time.sleep(0.01)
        s.sendall(data)
        s.close()

    def test_event(self):
        p = self.start("--t0", self.dir + "/t0")
        with open(self.dir + "/t0", "w") as f:
            f.write("%f\n" % (time.time() - 3))
        self.say(b"")
        self.say(b'{"event":"ready"}\n')
        out, err = p.communicate(timeout=5)
        got = json.loads(out)
        self.assertEqual((p.returncode, got["guest"]), (0, {"event": "ready"}))
        self.assertAlmostEqual(got["t"], 3, delta=0.5)
        self.assertFalse(os.path.exists(self.path))

    def test_real_agent(self):
        if not REAL:
            self.skipTest("needs UVM_AGENT")
        p = self.start()
        self.agent_process("--ready", self.path, "--unix", self.dir + "/agent")
        out, _ = p.communicate(timeout=10)
        self.assertEqual(json.loads(out)["guest"]["event"], "ready")

    def test_directory_replaced(self):
        p = self.start("--count", "2")
        shutil.rmtree(self.dir + "/vsock")
        self.say(b'{"n":1}\n{"n":2}')
        out, err = p.communicate(timeout=5)
        self.assertEqual([json.loads(x)["guest"]["n"] for x in out.splitlines()], [1, 2])

    def test_no_event(self):
        p = self.start("--timeout", "0.5")
        self.assertIn(b"no message", p.communicate(timeout=5)[1])
        self.assertEqual(p.returncode, 124)


FAKE_SSH = r"""#!/bin/sh
# Runs the command here, as sshd would with a login shell.
tty= master= op=
while :; do
  case $1 in
    -o|-p|-i) case $2 in ControlPath=none) ;; ControlPath=*) path=${2#ControlPath=} ;; esac; shift 2 ;;
    -O) op=$2; shift 2 ;;
    -M) master=1; shift ;;
    -tt) tty=1; shift ;;
    -*) shift ;;
    *) break ;;
  esac
done
shift; [ "$1" = -- ] && shift
if [ "$op" = check ]; then [ -e "$path" ]; exit; fi
if [ "$op" = exit ]; then rm -f "$path"; exit; fi
if [ -n "$master" ]; then : > "$path"; while [ -e "$path" ]; do sleep 0.05; done; exit; fi
if [ -n "$tty" ]; then exec python3 -c '
import os, pty, sys, signal, fcntl, termios, select
size = fcntl.ioctl(0, termios.TIOCGWINSZ, b"0" * 8)
pid, fd = pty.fork()
if not pid:
    fcntl.ioctl(0, termios.TIOCSWINSZ, size)
    os.execv("/bin/sh", ["sh", "-c", sys.argv[1]])
signal.signal(signal.SIGWINCH, lambda *a: fcntl.ioctl(fd, termios.TIOCSWINSZ, fcntl.ioctl(0, termios.TIOCGWINSZ, b"0" * 8)))
while True:
    for r in select.select([0, fd], [], [])[0]:
        try:
            data = os.read(r, 4096)
        except OSError:
            data = b""
        if not data:
            sys.exit(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]) & 255)
        os.write(fd if r == 0 else 1, data)
' "$*"; fi
exec /bin/sh -c "$*"
"""


class TestBench(Base):
    def bench(self, *args, **env):
        return subprocess.run([sys.executable, os.path.join(here, "chanbench.py"), "--json", self.dir + "/json",
                               "--seconds", "0.2", "-n", "10"] + list(args), stdin=subprocess.DEVNULL,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=170, env=dict(os.environ, **env))

    def results(self):
        with open(self.dir + "/json") as f:
            return {(r["channel"], r["test"]): r["result"] for r in map(json.loads, f)}

    def check(self, r, names):
        self.assertEqual((r.returncode, r.stderr), (0, b""), r.stdout.decode())
        got = self.results()
        self.assertEqual({c for c, _ in got}, set(names))
        for name in names:
            for test in ("stderr, exit code", "signal", "terminal, resize", "data"):
                self.assertTrue(got[name, test].startswith("ok"), got)
            self.assertGreater(got[name, "to guest"]["MB/s"], 0)
            self.assertGreater(got[name, "while from"]["echo"]["n"], 2)

    def test_vsock(self):
        self.start_vsock()
        self.check(self.bench("--vsock", self.dir), ["vsock"])

    def test_stream(self):
        t = TestMuxSocket()
        t.setUp()
        self.addCleanup(t.doCleanups)
        self.check(self.bench("--stream", "console=" + t.path), ["console"])

    def test_ssh(self):
        os.mkdir(self.dir + "/bin")
        with open(self.dir + "/bin/ssh", "w") as f:
            f.write(FAKE_SSH)
        os.chmod(self.dir + "/bin/ssh", 0o755)
        banner = socket.socket()
        banner.bind(("127.0.0.1", 0))
        banner.listen(8)
        self.addCleanup(hang_up, banner)

        def loop():
            while True:
                try:
                    s, _ = banner.accept()
                except OSError:
                    return
                s.sendall(b"SSH-2.0-fake\r\n")
                s.close()
        threading.Thread(target=loop, daemon=True).start()
        r = self.bench("--ssh", "root@127.0.0.1:%d" % banner.getsockname()[1], "--ssh-key", "/dev/null",
                       PATH=self.dir + "/bin:" + os.environ["PATH"])
        self.check(r, ["ssh", "ssh+cm"])
        self.assertIsInstance(self.results()["ssh", "connect"], dict)

    def test_nobody_there(self):
        r = self.bench("--vsock", self.dir, "--stream", self.dir + "/none")
        self.assertEqual(r.returncode, 1)
        self.assertIn(b"cannot connect", r.stderr)
        self.assertIn(b"cannot open", r.stderr)
        self.assertNotIn(b"Traceback", r.stderr)


if __name__ == "__main__":
    unittest.main(warnings="ignore")
