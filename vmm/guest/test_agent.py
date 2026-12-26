#!/usr/bin/env python3
"""Tests for the guest agent, over its Unix socket and a mux link on a pty.
Usage: test_agent.py AGENT [-k WORD] [--bench]
AGENT is a command line that ends where agent_main's arguments start, such as
"./uvm-init agent". Runs on Linux and macOS; run as root to cover user=."""
import argparse, hashlib, json, os, pty, random, select, shlex, shutil, signal, socket, struct, subprocess, sys
import tempfile, threading, time, tty

REQUEST, STDIN, STDIN_CLOSE, STDOUT, STDERR, EXIT, RESIZE, ERROR, SIGNAL, RESPONSE, ACK, CLOSE = range(1, 13)
MAGIC = b"\xfe\xc1"
WINDOW = 256 * 1024
LINUX = sys.platform.startswith("linux")


def frame(t, payload=b""):
    if not isinstance(payload, bytes):
        payload = json.dumps(payload).encode()
    return struct.pack(">BI", t, len(payload)) + payload


class Conn:
    def __init__(self, path):
        self.s = socket.socket(socket.AF_UNIX)
        self.s.connect(path)
        self.f = self.s.makefile("rb", 1 << 20)

    def send(self, t, payload=b""):
        self.s.sendall(frame(t, payload))

    def recv(self):
        h = self.f.read(5)
        if len(h) < 5:
            return None
        t, n = struct.unpack(">BI", h)
        return t, self.f.read(n)

    def close(self):
        self.s.shutdown(socket.SHUT_RDWR)
        self.f.close()
        self.s.close()


class Result:
    def __init__(self):
        self.out, self.err, self.status, self.error, self.frames = b"", b"", None, None, []


def collect(c, r=None):
    r = r or Result()
    while (f := c.recv()):
        t, p = f
        r.frames.append(t)
        if t == STDOUT: r.out += p
        elif t == STDERR: r.err += p
        elif t == EXIT: r.status = json.loads(p)["status"]
        elif t == ERROR: r.error = p.decode()
        elif t == RESPONSE: r.response = json.loads(p)
        elif t == CLOSE: break
    return r


def run(connect, argv, stdin=b"", **kw):
    c = connect()
    c.send(REQUEST, dict(op="exec", argv=argv, **kw))
    if stdin is not None:
        if stdin:
            c.send(STDIN, stdin)
        c.send(STDIN_CLOSE)
    r = collect(c)
    c.close()
    return r


def sh(connect, script, **kw):
    return run(connect, ["/bin/sh", "-c", script], **kw)


def eq(a, b):
    if a != b:
        raise AssertionError("%.300r != %.300r" % (a, b))


def alive(marker):
    out = subprocess.run(["ps", "-A", "-o", "pid=,stat=,args="] if not LINUX else ["ps", "-eo", "pid=,stat=,args="],
                         capture_output=True, text=True).stdout
    return [l for l in out.splitlines() if marker in l and " Z" not in l[:14]]


def wait_for(cond, secs=5):
    end = time.time() + secs
    while time.time() < end:
        if cond():
            return True
        time.sleep(0.01)
    return False


# --- protocol over a connection of its own ---

def t_ping(A):
    c = A.connect(); c.send(REQUEST, {"op": "ping", "later": [1, {"x": None}]})
    t, p = c.recv(); eq(t, RESPONSE); i = json.loads(p)
    eq(i["version"], 1); assert i["osVersion"] and i["hostname"]
    assert 0 < i["startNs"] <= i["listenNs"] <= i["nowNs"], i
    assert abs(i["agentStartTime"] - time.time()) < 3600
    eq(c.recv(), None); c.close()


def t_swift_client(A):
    """The exact bytes of the uvm CLI: JSONEncoder escapes slashes and omits nil."""
    c = A.connect()
    c.s.sendall(frame(REQUEST, rb'{"argv":["\/bin\/echo","h\u00e9","\/"],"tty":false,"op":"exec","env":{},"rows":24,"cols":80}'))
    c.send(STDIN_CLOSE)
    r = collect(c); eq((r.out, r.err, r.status), ("hé /\n".encode(), b"", 0))
    eq(r.frames[-1], EXIT); c.close()


def t_status(A):
    for script, want in (("exit 0", 0), ("exit 7", 7), ("exit 255", 255), ("kill -9 $$", 137), ("kill -TERM $$", 143)):
        eq(sh(A.connect, script).status, want)
    r = run(A.connect, ["/no/such"]); eq(r.status, 127); assert "No such file" in r.error
    r = run(A.connect, ["no-such-cmd"]); eq(r.status, 127); assert "not found" in r.error
    r = run(A.connect, ["/etc/passwd"]); eq(r.status, 126)
    r = run(A.connect, ["/"]); eq(r.status, 126)
    r = run(A.connect, ["true"], cwd="/no/such"); eq(r.status, 126); assert "directory" in r.error
    r = run(A.connect, ["true"], user="nobody-here"); assert "no such user" in r.error


def t_streams(A):
    r = sh(A.connect, "echo out; echo err >&2; cat; echo err2 >&2", stdin=b"in\n")
    eq((r.out, r.err, r.status), (b"out\nin\n", b"err\nerr2\n", 0))


def t_env_cwd(A):
    r = sh(A.connect, 'pwd -P; echo "$FOO|$HOME|$USER|$PATH|${TERM-none}"', cwd="/usr", env={"FOO": "a b=c\n\"é"})
    l = r.out.decode().split("\n"); eq(l[0], "/usr")
    text = "\n".join(l[1:]); assert text.startswith('a b=c\n"é|'), text
    assert "/usr/bin:/bin" in text and "|root|" in text, text
    r = run(A.connect, ["printenv", "PATH"], env={"PATH": "/usr/bin:/bin"}); eq(r.out, b"/usr/bin:/bin\n")
    r = run(A.connect, [], stdin=b"echo $0\n"); eq((r.out, r.status), (b"-sh\n", 0))
    r = run(A.connect, ["bin/echo", "rel"], cwd="/usr"); eq(r.out, b"rel\n")
    for bad in ({"env": {"A=B": "x"}}, {"env": {"A": 1}}, {"argv": [1]}, {"argv": ["a\0b"]}, {"argv": "x"}, {"cwd": 3}):
        q = {"op": "exec", "argv": ["true"]}; q.update(bad)
        c = A.connect(); c.send(REQUEST, q); r = collect(c); assert r.error, bad; c.close()


def t_clean_child(A):
    """Default signals, empty mask, own session, and no descriptors but 0 to 2."""
    if not LINUX:
        return
    signals = "grep -E 'SigBlk|SigIgn' /proc/self/status"
    r = sh(A.connect, signals + "; ls /proc/self/fd; ps -o pid=,pgid=,sid= -p $$")
    l = r.out.decode().split(); masks = int(l[1], 16), int(l[3], 16)
    if any(masks):  # Where a container refuses clone3, glibc's posix_spawn leaves its own two signals ignored.
        with tempfile.TemporaryFile("w+") as f:
            os.waitpid(os.posix_spawn("/bin/sh", ["sh", "-c", signals], {"PATH": "/usr/bin:/bin"}, setsigmask=[], setsigdef=signal.valid_signals(),
                                      file_actions=[(os.POSIX_SPAWN_DUP2, f.fileno(), 1)]), 0)
            f.seek(0); own = f.read().split()
        eq(masks, (int(own[1], 16), int(own[3], 16))); print("   skipped: posix_spawn itself leaves signals blocked or ignored on this machine: %x %x" % masks)
    eq(l[4:8], ["0", "1", "2", "3"])  # 3 is ls's own
    eq(l[8], l[9]); eq(l[9], l[10])


def t_user(A):
    if os.getuid() or not LINUX:
        return
    r = sh(A.connect, "id -u; id -g; id -G; echo $HOME $USER", user="nobody", cwd="/")
    l = r.out.decode().split("\n"); eq(l[0], "65534"); assert "nobody" in l[3], l
    eq(sh(A.connect, "id -u; id -g; echo $HOME", user="1234:77").out, b"1234\n77\n/\n")
    eq(sh(A.connect, "id -u; id -g", user="0").out, b"0\n0\n")
    eq(sh(A.connect, "id -u; id -g", user="0:5").out, b"0\n5\n")
    r = sh(A.connect, "tty; echo hi > $(tty); id -u; ls /proc/self/fd", user="1234:77", tty=True)
    assert b"hi\r\n1234\r\n" in r.out, r.out
    r = run(A.connect, ["/root/x"], user="1234"); eq(r.status, 126)


def pump(c, data_iter):
    for b in data_iter:
        c.send(STDIN, b)
    c.send(STDIN_CLOSE)


def bulk(A, total, piece):
    block = random.randbytes(piece)
    c = A.connect(); c.send(REQUEST, {"op": "exec", "argv": ["cat"]})
    want, got, n = hashlib.sha256(), hashlib.sha256(), 0
    for _ in range(total // piece):
        want.update(block)
    th = threading.Thread(target=pump, args=(c, (block for _ in range(total // piece)))); th.start()
    st = None
    while (f := c.recv()):
        if f[0] == STDOUT:
            got.update(f[1]); n += len(f[1])
        elif f[0] == EXIT:
            st = json.loads(f[1])["status"]
    th.join(); c.close()
    eq((st, n), (0, total // piece * piece)); eq(got.digest(), want.digest())


def t_bulk(A):
    t = time.time(); bulk(A, A.bulk, 1 << 20); t = time.time() - t
    print("   %d MB through cat: %.2f s, %.0f MB/s each way" % (A.bulk >> 20, t, A.bulk / t / 1e6))
    bulk(A, 1 << 20, 97)


def t_both_outputs(A):
    r = sh(A.connect, "(head -c 3000000 /dev/zero | tr '\\0' e >&2) & head -c 3000000 /dev/zero | tr '\\0' o; wait")
    eq((r.out, r.err, r.status), (b"o" * 3000000, b"e" * 3000000, 0))


def t_parallel(A):
    errs = []

    def one(i):
        try:
            data = random.randbytes(200000)
            r = sh(A.connect, "cat; echo e%d >&2; exit %d" % (i, i % 200), stdin=data)
            eq((r.out == data, r.err, r.status), (True, b"e%d\n" % i, i % 200))
        except BaseException as e:
            errs.append((i, repr(e)))
    for n in (50, 200):
        ths = [threading.Thread(target=one, args=(i,)) for i in range(n)]
        t = time.time(); [x.start() for x in ths]; [x.join() for x in ths]
        assert not errs, errs[:3]
        print("   %d at once: %.2f s" % (n, time.time() - t))


def t_tty(A):
    c = A.connect()
    c.send(REQUEST, {"op": "exec", "argv": ["/bin/sh", "-c",
           "trap 'stty size' WINCH; tty; stty size; test -t 0 && test -t 1 && test -t 2 && echo T=$TERM; "
           "while :; do read x && echo got:$x && [ \"$x\" = q ] && exit 3; done"],
           "tty": True, "rows": 33, "cols": 101})
    out = b""

    def until(what):
        nonlocal out
        while what not in out:
            f = c.recv(); assert f and f[0] == STDOUT, (f, out)
            out += f[1]
        out = out.split(what, 1)[1]
    until(b"33 101\r\n"); until(b"T=xterm-256color\r\n")
    c.send(RESIZE, {"rows": 40, "cols": 90}); until(b"40 90\r\n")
    c.send(STDIN, b"hello\n"); until(b"got:hello\r\n")
    c.send(STDIN, b"q\n"); r = collect(c); eq(r.status, 3); c.close()

    c = A.connect(); c.send(REQUEST, {"op": "exec", "argv": ["sleep", "100"], "tty": True})
    time.sleep(0.2); c.send(STDIN, b"\x03"); r = collect(c); eq(r.status, 130); c.close()
    r = run(A.connect, ["cat"], tty=True); eq(r.status, 0)
    r = run(A.connect, ["seq", "1", "200000"], tty=True)
    eq(r.out.replace(b"\r", b""), b"".join(b"%d\n" % i for i in range(1, 200001)))


def t_signal(A):
    c = A.connect(); c.send(REQUEST, {"op": "exec", "argv": ["/bin/sh", "-c", "trap 'echo usr; exit 9' USR1; echo up; while :; do sleep 0.05; done"]})
    eq(c.recv(), (STDOUT, b"up\n")); c.send(SIGNAL, {"signal": int(signal.SIGUSR1)})
    r = collect(c); eq((r.out, r.status), (b"usr\n", 9)); c.close()
    # It gets past input that the command isn't reading, and reaches the whole group.
    c = A.connect(); c.send(REQUEST, {"op": "exec", "argv": ["/bin/sh", "-c", "sleep 100 | sleep 100"]})
    c.send(STDIN, b"x" * 200000); c.send(SIGNAL, {"signal": 0}); c.send(SIGNAL, {"signal": 15})
    r = collect(c); eq(r.status, 143); c.close()


def t_disconnect(A):
    def gone(script, tty=False, before=lambda c: None, close=lambda c: c.close()):
        m = "31%07d" % random.randrange(10 ** 7)
        c = A.connect(); c.send(REQUEST, {"op": "exec", "argv": ["/bin/sh", "-c", script.replace("N", m)], "tty": tty})
        assert wait_for(lambda: alive(m)), script
        time.sleep(0.05); before(c); close(c)
        t = time.time(); assert wait_for(lambda: not alive(m)), (script, alive(m)); return time.time() - t
    gone("sleep N")
    gone("sleep N & sleep N | sleep N")
    gone("trap '' HUP TERM; sleep N; sleep N")
    gone("sleep N & yes")
    gone("sleep N", tty=True)
    gone("set -m; sleep N & sleep N & wait", tty=True)
    gone("trap '' HUP; set -m; sleep N & sleep N", tty=True)
    gone("sleep N", close=lambda c: c.s.shutdown(socket.SHUT_WR))
    gone("sleep N", close=lambda c: c.s.sendall(b"\x63\0\0\0\1x"))
    # A host that has stopped reading as well as writing.
    k = A.connect(); k.send(REQUEST, {"op": "exec", "argv": ["yes"]}); time.sleep(0.2); k.s.shutdown(socket.SHUT_WR)
    if LINUX and hasattr(A, "base_threads"):
        assert wait_for(lambda: len(os.listdir("/proc/%d/task" % A.p.pid)) <= A.base_threads), "stuck"
    k.close()

    def fill(k):
        k.s.setblocking(False)
        try:
            while True:
                k.s.send(frame(STDIN, b"z" * 60000)[:60005])
        except BlockingIOError:
            pass
    gone("sleep N", before=fill)


def t_background(A):
    """What the command left running may keep its output open."""
    m = "32%07d" % random.randrange(10 ** 7)
    t = time.time(); r = sh(A.connect, "sleep %s & echo ok" % m); t = time.time() - t
    eq((r.out, r.status), (b"ok\n", 0)); assert t < 1.5, t; assert alive(m); subprocess.run(["pkill", "-f", m])
    r = sh(A.connect, "(for i in 1 2 3 4 5; do sleep 0.1; echo $i; done) &"); eq(r.out, b"1\n2\n3\n4\n5\n")
    r = sh(A.connect, "exec >&- 2>&-; sleep 0.3; exit 4"); eq(r.status, 4)


def t_started(A):
    c = A.connect(); c.send(REQUEST, {"op": "exec", "argv": ["/bin/sh", "-c", "echo $$"], "started": True})
    r = collect(c); eq(r.frames[0], RESPONSE); eq(int(r.out), r.response["pid"]); c.close()


def put(connect, path, data, piece=1 << 20, **kw):
    c = connect(); c.send(REQUEST, dict(op="put", path=path, **kw))
    for i in range(0, len(data), piece):
        c.send(STDIN, data[i:i + piece])
    c.send(STDIN_CLOSE); r = collect(c); c.close(); return r


def get(connect, path):
    c = connect(); c.send(REQUEST, {"op": "get", "path": path}); r = collect(c); c.close(); return r


def t_files(A):
    with tempfile.TemporaryDirectory() as d:
        for n in (0, 1, 5000000):
            data, p = random.randbytes(n), d + "/f é"
            eq(put(A.connect, p, data, mode=0o751).response, {"bytes": n})
            eq(os.stat(p).st_mode & 0o7777, 0o751); eq(open(p, "rb").read() == data, True)
            r = get(A.connect, p); eq((r.out == data, r.response, r.status), (True, {"size": n, "mode": 0o751}, 0))
        os.symlink(p, d + "/link"); put(A.connect, d + "/link", b"new"); eq(open(p, "rb").read(), b"new")
        assert os.path.islink(d + "/link")
        for bad in (d, d + "/no/x", "", "/dev/null"):
            assert put(A.connect, bad, b"x").error, bad
        for bad in (d, d + "/no", "/dev/zero"):
            assert get(A.connect, bad).error, bad
        os.mkfifo(d + "/fifo"); assert get(A.connect, d + "/fifo").error
        c = A.connect(); c.send(REQUEST, {"op": "put", "path": p}); c.send(STDIN, b"half"); time.sleep(0.1); c.close()
        assert wait_for(lambda: len(os.listdir(d)) == 3), os.listdir(d); eq(open(p, "rb").read(), b"new")


class Server:
    """A TCP server in the "guest": serve(socket) runs for each connection."""
    def __init__(self, serve, family=socket.AF_INET, host="127.0.0.1"):
        self.l = socket.socket(family); self.l.bind((host, 0)); self.l.listen(200)
        self.port, self.ends = self.l.getsockname()[1], []
        self.t = threading.Thread(target=self.accept, args=(serve,), daemon=True); self.t.start()

    def accept(self, serve):
        while True:
            try:
                s, _ = self.l.accept()
            except OSError:
                return
            threading.Thread(target=self.one, args=(serve, s), daemon=True).start()

    def one(self, serve, s):
        try:
            self.ends.append(serve(s))
        except OSError as e:
            self.ends.append(type(e).__name__)
        s.close()

    def close(self):
        self.l.shutdown(socket.SHUT_RDWR); self.l.close()


def echo(s):
    while (b := s.recv(1 << 18)):
        s.sendall(b)
    return "end"


def dial(A, port, early=b"", **kw):
    """The connection as a byte stream, or the error's text."""
    s = A.connect().s; s.sendall(frame(REQUEST, dict(op="connect", port=port, **kw)) + early); s.settimeout(20)
    t, n = struct.unpack(">BI", s.recv(5, socket.MSG_WAITALL)); p = s.recv(n, socket.MSG_WAITALL)
    if t == RESPONSE:
        eq(json.loads(p), {"connected": True}); return s
    eq(t, ERROR); s.close(); return p.decode()


def read_all(s):
    b = bytearray()
    while (d := s.recv(1 << 18)):
        b += d
    return bytes(b)


def reset(s):
    s.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0)); s.close()


def t_connect(A):
    six = [(socket.AF_INET6, "::1")] if os.path.exists("/proc/net/if_inet6") or not LINUX else []
    for family, host in [(socket.AF_INET, "127.0.0.1")] + six:
        S = Server(echo, family, host)
        for n in (0, 1, 70000, 20 << 20):
            data = random.randbytes(n); s = dial(A, S.port, data[:3000])
            w = threading.Thread(target=lambda: (s.sendall(data[3000:]), s.shutdown(socket.SHUT_WR))); w.start()
            eq(read_all(s) == data, True); w.join(); s.close()
        s = dial(A, S.port, host=host); s.sendall(b"x"); eq(s.recv(9), b"x"); s.close()
        assert wait_for(lambda: len(S.ends) == 5); eq(S.ends[:4], ["end"] * 4); eq(S.ends[4], "ConnectionResetError"); S.close()
        r = dial(A, S.port); assert r.startswith("refused: nothing listens on port %d" % S.port), r
    r = dial(A, 80, host="127.0.0.77"); assert r.startswith("refused: "), r
    for bad in ({"port": 0}, {"port": 65536}, {"port": "80"}, {"port": 80, "host": "localhost"}, {"port": 80, "host": 7}, {"port": 80, "host": ""}):
        port = bad.pop("port"); r = dial(A, port, **bad); assert r and not r.startswith("refused"), (bad, r)


def t_connect_half_close(A):
    S = Server(lambda s: (s.sendall(b"hello" * 200000), s.shutdown(socket.SHUT_WR), hashlib.sha256(read_all(s)).digest())[2])
    s = dial(A, S.port); eq(read_all(s), b"hello" * 200000); data = random.randbytes(3 << 20)  # the server's end first
    time.sleep(0.1); s.sendall(data); s.shutdown(socket.SHUT_WR); assert wait_for(lambda: S.ends)
    eq(S.ends, [hashlib.sha256(data).digest()]); s.close(); S.close()
    S = Server(lambda s: s.sendall(b"%d" % len(read_all(s))))
    s = dial(A, S.port); s.sendall(data); s.shutdown(socket.SHUT_WR); eq(read_all(s), b"%d" % len(data)); s.close(); S.close()


def t_connect_resets(A):
    # The host closes at once: the server gets a reset, not an end, whether it writes, reads or waits.
    for serve in (lambda s: s.recv(9) and s.recv(9), lambda s: [s.sendall(b"x" * 65536) for _ in range(10000)], echo):
        S = Server(serve); s = dial(A, S.port, b"early"); time.sleep(0.1); s.close()
        assert wait_for(lambda: S.ends), "the server never heard of it"; assert S.ends[0] in ("ConnectionResetError", "BrokenPipeError"), S.ends; S.close()
    # A server that doesn't read: the host's end is noticed although nothing moves.
    left = threading.Event(); S = Server(lambda s: (left.wait(20), read_all(s)))
    s = dial(A, S.port); s.settimeout(0.3)
    try:
        while True: s.sendall(b"y" * 65536)
    except socket.timeout:
        pass
    threads = lambda: len(os.listdir("/proc/%d/task" % A.p.pid)) if LINUX else A.base_threads
    s.close(); assert wait_for(lambda: threads() <= A.base_threads if LINUX else True); left.set()
    assert wait_for(lambda: S.ends); eq(S.ends, ["ConnectionResetError"]); S.close()
    # The server resets: the host gets an end, and can't write for long.
    S = Server(lambda s: (s.recv(5), reset(s))); s = dial(A, S.port, b"early"); eq(s.recv(9), b"")
    assert wait_for(lambda: broken(s)); s.close(); S.close()
    # The server answers and closes while the host still sends: the answer arrives whole.
    S = Server(lambda s: (s.recv(5), s.shutdown(socket.SHUT_RD), s.sendall(b"no" * 300000))); s = dial(A, S.port, b"early")
    got = []; r = threading.Thread(target=lambda: got.append(read_all(s))); r.start(); r.join(20); eq(got, [b"no" * 300000])
    assert wait_for(lambda: broken(s)); s.close(); S.close()


def broken(s):
    try:
        s.sendall(b"z" * 1000)
    except OSError:
        return True


def t_connect_many(A):
    S, errs = Server(echo), []

    def one(i):
        try:
            data = random.randbytes(100000 + i); s = dial(A, S.port, data[:i]); s.sendall(data[i:]); s.shutdown(socket.SHUT_WR)
            eq(read_all(s) == data, True); s.close()
        except BaseException as e:
            errs.append(repr(e))
    idle = [dial(A, S.port) for _ in range(20)]
    stuck = dial(A, S.port); stuck.setblocking(False)  # never reads the echo
    try:
        while True: stuck.send(b"s" * 65536)
    except BlockingIOError:
        pass
    ths = [threading.Thread(target=one, args=(i,)) for i in range(150)]
    [x.start() for x in ths]; [x.join() for x in ths]; assert not errs, errs[:3]
    for s in idle: s.sendall(b"still"); eq(s.recv(9), b"still"); s.close()
    stuck.close(); t = time.time()
    for _ in range(300):
        s = dial(A, S.port, b"x"); eq(s.recv(1), b"x"); s.close()
    a = (time.time() - t) / 300; s = dial(A, S.port); t = time.time()
    for _ in range(2000):
        s.sendall(b"x"); s.recv(1)
    print("   a connection %.0f us, a round trip %.0f us" % (a * 1e6, (time.time() - t) / 2000 * 1e6)); s.close()
    s = dial(A, S.port); n = A.bulk; t = time.time(); block = b"b" * (1 << 20)
    w = threading.Thread(target=lambda: ([s.sendall(block) for _ in range(n >> 20)], s.shutdown(socket.SHUT_WR))); w.start()
    got = 0
    while (d := s.recv(1 << 20)): got += len(d)
    w.join(); eq(got, n); print("   echo of %d MB: %.0f MB/s each way" % (n >> 20, n / (time.time() - t) / 1e6)); s.close(); S.close()


def t_bad_frames(A):
    for raw in (b"\x63\0\0\0\0", b"\x01\xff\xff\xff\xff", b"\0\0\0\0\0", frame(STDIN, b"x"), frame(REQUEST, b"{"),
                frame(REQUEST, b"[]"), frame(REQUEST, b"{}"), frame(REQUEST, {"op": "fly"}), frame(REQUEST, {"op": 1}),
                frame(REQUEST, b"[" * 100000), frame(REQUEST, b"")):
        c = A.connect(); c.s.sendall(raw); r = collect(c); assert r.error, raw[:20]; c.close()
    for raw in (b"", b"\x01", b"\x01\0\0\0\x09{"):
        c = A.connect(); c.s.sendall(raw); c.close()


def mutate(rng, b):
    b = bytearray(b)
    for _ in range(rng.randrange(1, 6)):
        k = rng.randrange(4)
        i = rng.randrange(len(b) + 1) if b else 0
        if k == 0: b[i:i] = rng.randbytes(rng.randrange(1, 9))
        elif k == 1: del b[i:i + rng.randrange(1, 9)]
        elif k == 2 and i < len(b): b[i] = rng.randrange(256)
        elif k == 3: b[i:i] = b[i:i + 40]
    return bytes(b)


SEEDS = [json.dumps(x).encode() for x in (
    {"op": "ping"}, {"op": "exec", "argv": ["true", "é\n\"\\"], "env": {"A": "b"}, "tty": True, "rows": 1e3, "cols": -0.5e-2},
    {"op": "exec", "argv": ["true"], "cwd": "/", "user": "0:0", "x": [None, True, False, [[]], {}, {"y": {"z": 1}}]})] + [
    b'{"op":"connect","port":1,"host":"::1"}', rb'{"op":"exec","argv":["\ud83d\ude00\u0041\/\b\f\n\r\t","true"]}']


def t_fuzz(A):
    rng = random.Random(1)
    for i in range(A.fuzz):
        body = mutate(rng, rng.choice(SEEDS))
        if b"shutdown" in body or b"put" in body:
            continue
        raw = frame(REQUEST, body) + frame(RESIZE, {"rows": 3, "cols": 4}) + frame(SIGNAL, mutate(rng, b'{"signal":1}')) + frame(STDIN_CLOSE)
        if i % 3 == 0:
            raw = mutate(rng, raw)
        c = A.connect()
        try:
            for j in range(0, len(raw), k := rng.choice((1, 7, 4096))):
                c.s.sendall(raw[j:j + k])
            c.s.shutdown(socket.SHUT_WR)
            while c.s.recv(65536):
                pass
        except OSError:
            pass
        c.f.close(); c.s.close()
    t_ping(A)


def t_ready(A):
    with tempfile.TemporaryDirectory() as d:
        l = socket.socket(socket.AF_UNIX); l.bind(d + "/r"); l.listen(1); l.settimeout(5)
        p = subprocess.Popen(A.cmd + ["--no-vsock", "--unix", d + "/a", "--ready", d + "/r"])
        s, _ = l.accept(); line = s.makefile("rb").readline(); s.close()
        i = json.loads(line); eq(i["event"], "ready"); eq(i["pid"], p.pid); assert i["startNs"] <= i["listenNs"]
        eq(run(lambda: Conn(d + "/a"), ["echo", "x"]).out, b"x\n"); p.kill(); p.wait()
        p = subprocess.Popen(A.cmd + ["--no-vsock", "--unix", d + "/b", "--ready", "/no/such"], stderr=subprocess.DEVNULL)
        assert wait_for(lambda: os.path.exists(d + "/b")); time.sleep(0.05)
        eq(run(lambda: Conn(d + "/b"), ["echo", "x"]).out, b"x\n"); p.kill(); p.wait()


def t_take_over(A):
    """Agents relieve each other: a running command goes on, and no connection is refused meanwhile."""
    with tempfile.TemporaryDirectory() as d:
        connect, pid = lambda: Conn(d + "/a"), lambda: json.loads(run_ping(connect))["pid"]
        new = lambda: subprocess.Popen(A.cmd + ["--no-vsock", "--unix", d + "/a", "--take-over", d + "/t"])
        old = new(); assert wait_for(lambda: os.path.exists(d + "/a") and os.path.exists(d + "/t")); eq(pid(), old.pid)
        stop, bad, n = [], [], [0]

        def ask():
            while not stop:
                try:
                    n[0] += 1; eq(run(connect, ["echo", "x"]).out, b"x\n")
                except Exception as e:
                    bad.append(repr(e))
        busy = [threading.Thread(target=ask) for _ in range(4)]
        for t in busy: t.start()
        for _ in range(10):
            c = connect(); c.send(REQUEST, dict(op="exec", argv=["/bin/sh", "-c", "echo a; read x; echo $x"]))
            eq(c.recv(), (STDOUT, b"a\n")); p = new()
            assert wait_for(lambda: pid() == p.pid); assert old.poll() is None
            time.sleep(0.05); c.send(STDIN, b"b\n"); r = collect(c); eq((r.out, r.status), (b"b\n", 0)); c.close()
            eq(old.wait(5), 0); old = p
        stop.append(1)
        for t in busy: t.join()
        eq(bad, []); assert n[0] > 50, n; print("   %d commands across 10 changes" % n[0])
        old.kill(); old.wait(); p = new()
        assert wait_for(lambda: p.poll() is None and try_ping(connect) == p.pid); p.kill(); p.wait()


def t_layers(A):
    """Only for build/agent-linux, whose "layer FOLDER..." does what the disks service does after a mount."""
    if not LINUX or A.cmd[-1] != "agent":
        return
    notes = "/tmp/uvm-layers"
    shutil.rmtree(notes, ignore_errors=True)
    with tempfile.TemporaryDirectory() as d:
        def layer(name, text):
            os.makedirs(d + "/" + name + "/bin"); tool = d + "/" + name + "/bin/uvmtool"
            with open(tool, "w") as f: f.write("#!/bin/sh\necho %s\n" % name)
            os.chmod(tool, 0o755)
            if text is not None:
                with open(d + "/" + name + "/uvm-layer.json", "w") as f: f.write(text)
            return d + "/" + name
        layers = [layer("late", '{"path": ["bin"]}'), layer("plain", None), layer("early", '{"order": 5, "path": ["bin", "../x", "/etc", "a:b"], "services": ["jobs/a.plist"], "libraries": true}'),
                  layer("broken", '{"path": ["bin"]'), layer("list", "[]"), layer("odd", '{"order": "x", "path": "bin"}')]
        p = subprocess.Popen(A.cmd + ["--no-vsock", "--unix", d + "/a", "--layers", "6"])
        assert wait_for(lambda: os.path.exists(d + "/a")); connect = lambda: Conn(d + "/a")
        got, t = [], time.time()
        w = threading.Thread(target=lambda: got.append(run(connect, ["uvmtool"]))); w.start(); time.sleep(0.2); eq(got, [])
        q = subprocess.run(A.cmd[:-1] + ["layer"] + layers, capture_output=True, text=True); eq((q.returncode, q.stderr.count("\n")), (2, 5))
        w.join(5); eq((got[0].out, got[0].status), (b"early\n", 0))
        eq(sh(connect, "echo $PATH").out.decode().split(":")[:3], [d + "/early/bin", d + "/late/bin", "/opt/homebrew/bin"])
        eq(run(connect, ["/bin/sh", "-c", "echo $PATH"], env={"PATH": "/bin"}).out, b"/bin\n")
        eq(open(notes + "/005-002").read(), "path %s/early/bin\nservice %s/early/jobs/a.plist\nlibraries %s/early\n" % (d, d, d))
        p.kill(); p.wait()
    shutil.rmtree(notes)


def run_ping(connect):
    c = connect(); c.send(REQUEST, {"op": "ping"}); t, p = c.recv(); c.close(); eq(t, RESPONSE); return p


def try_ping(connect):
    try:
        return json.loads(run_ping(connect))["pid"]
    except OSError:
        return None


def t_refresh(A):
    d = A.d.name + "/shared"; os.makedirs(d + "/dir/empty")
    files = {"a": b"x" * 70000, "dir/b \"c\"": b"y", "none": b""}
    for n, b in files.items():
        open(d + "/" + n, "wb").write(b)
    os.symlink("a", d + "/link")
    def ask(**kw):
        c = A.connect(); c.send(REQUEST, dict(op="refresh", **kw)); r = collect(c); c.close(); return r
    paths = ["a", "dir/b \"c\"", "none", "gone", "dir", "dir/empty", "link"]
    eq(ask(at=d, names=paths).response, {"refreshed": 7}); eq(ask(at=d, contents=paths, names=["a"]).response, {"refreshed": 8})
    eq(ask(at=d, names=["a"] * 20000).response, {"refreshed": 20000})
    eq(ask(at=d, names=[1, None, "x" * 5000]).response, {"refreshed": 0})
    eq(ask(top="1", contents=["a"]).response, {"refreshed": 0})
    for n, b in files.items():
        eq(open(d + "/" + n, "rb").read(), b)
    eq(sorted(os.listdir(d)), ["a", "dir", "link", "none"]); assert os.path.isdir(d + "/dir/empty")
    assert "needs" in ask(at=d, names="a").error and "needs" in ask(names=[]).error


def t_no_leaks(A):
    time.sleep(0.3)
    if LINUX:
        assert wait_for(lambda: len(os.listdir("/proc/%d/fd" % A.p.pid)) <= A.base_fds, 10), \
            (A.base_fds, [os.readlink("/proc/%d/fd/%s" % (A.p.pid, f)) for f in os.listdir("/proc/%d/fd" % A.p.pid)])
        assert wait_for(lambda: len(os.listdir("/proc/%d/task" % A.p.pid)) <= A.base_threads, 10), "threads"
    kids = subprocess.run(["pgrep", "-P", str(A.p.pid)], capture_output=True, text=True).stdout.split()
    eq(kids, [])


# --- the same over one byte stream ---

class Link:
    def __init__(self, fd):
        self.fd, self.streams, self.next, self.lock = fd, {}, 1, threading.Lock()
        self.cond, self.link, self.junk = threading.Condition(), [], 0
        self.stop, self.thread = False, threading.Thread(target=self.reader, daemon=True)
        self.thread.start()

    def write(self, b):
        with self.lock:
            while b:
                b = b[os.write(self.fd, b[:4096]):]

    def reader(self):
        buf = b""
        while not self.stop:
            if not select.select([self.fd], [], [], 0.05)[0]:
                continue
            try:
                d = os.read(self.fd, 1 << 16)
            except OSError:
                return
            if not d:
                return
            buf += d
            while True:
                i = buf.find(MAGIC)
                if i < 0 or len(buf) < i + 11:
                    break
                self.junk += i
                sid, t, n = struct.unpack(">IBI", buf[i + 2:i + 11])
                if len(buf) < i + 11 + n:
                    break
                p, buf = buf[i + 11:i + 11 + n], buf[i + 11 + n:]
                with self.cond:
                    if sid == 0:
                        self.link.append((t, p))
                        for s in self.streams.values() if t in (ERROR, CLOSE) else ():
                            s.q.append((CLOSE, b""))
                        self.streams = {} if t in (ERROR, CLOSE) else self.streams
                    elif sid in self.streams:
                        s = self.streams[sid]
                        if t == ACK:
                            s.credit += struct.unpack(">I", p)[0]
                        else:
                            s.q.append((t, p))
                        if t == CLOSE:
                            del self.streams[sid]
                    self.cond.notify_all()

    def wait_link(self, t, secs=5):
        with self.cond:
            assert self.cond.wait_for(lambda: any(x[0] == t for x in self.link), secs), ("no", t, self.link)
            r = [x for x in self.link if x[0] == t][0]; self.link = []
            return r[1]

    def open(self):
        with self.cond:
            sid, self.next = self.next, self.next + 1
            s = self.streams[sid] = Stream(self, sid)
        return s


class Stream:
    def __init__(self, link, sid):
        self.link, self.sid, self.q, self.credit, self.closed = link, sid, [], WINDOW, False

    def raw(self, t, p):
        self.link.write(MAGIC + struct.pack(">I", self.sid) + frame(t, p))

    def send(self, t, p=b""):
        if t != STDIN:
            return self.raw(t, p)
        for i in range(0, len(p), 4096):
            piece = p[i:i + 4096]
            with self.link.cond:
                self.link.cond.wait_for(lambda: self.credit >= len(piece) or self.closed)
                self.credit -= len(piece)
            self.raw(t, piece)

    def recv(self):
        with self.link.cond:
            assert self.link.cond.wait_for(lambda: self.q, 60), "mux: nothing for 60 s"
            f = self.q.pop(0)
        self.closed = f[0] == CLOSE
        return None if self.closed else f

    def close(self):
        if not self.closed:
            self.raw(CLOSE, b"")
            while self.recv():
                pass


class Mux:
    """An agent whose device is the other side of a pty."""
    def __init__(self, cmd):
        self.mark = "33%06d" % random.randrange(10 ** 6)
        self.d = tempfile.TemporaryDirectory(); self.dev = self.d.name + "/dev"; self.master = None
        self.p = subprocess.Popen(cmd + ["--no-vsock", "--mux", self.dev]); time.sleep(0.05); self.plug()

    def plug(self):
        if self.master is not None:
            self.link.stop = True; self.link.thread.join(); os.unlink(self.dev); os.close(self.master)
        self.master, slave = pty.openpty(); tty.setraw(slave)
        self.slave = slave
        os.symlink(os.ttyname(slave), self.dev)
        self.link = Link(self.master)
        hello = json.loads(self.link.wait_link(RESPONSE)); eq(hello["pid"], self.p.pid)
        os.close(slave)
        self.link.write(MAGIC + b"\0\0\0\0" + frame(CLOSE)); self.link.wait_link(CLOSE)

    def connect(self):
        return self.link.open()


def t_mux(A):
    M = Mux(A.cmd)
    try:
        for t in (t_ping, t_status, t_streams, t_env_cwd, t_both_outputs, t_tty, t_signal, t_started, t_files, t_background):
            t(M)
        s = M.connect(); s.send(REQUEST, {"op": "connect", "port": 80}); r = collect(s); assert "vsock only" in r.error, r.error
        r = run(M.connect, ["cat"], stdin=(d := random.randbytes(3000000))); eq((r.out == d, r.status), (True, 0))
        errs = []

        def one(i):
            try:
                data = random.randbytes(100000)
                r = sh(M.connect, "cat; exit %d" % i, stdin=data); eq((r.out == data, r.status), (True, i))
            except BaseException as e:
                errs.append(repr(e))
        ths = [threading.Thread(target=one, args=(i,)) for i in range(40)]
        # A command that never reads its input holds up nobody else.
        stuck = M.connect(); stuck.send(REQUEST, {"op": "exec", "argv": ["sleep", M.mark + "1"]}); stuck.send(STDIN, b"s" * WINDOW)
        [x.start() for x in ths]; [x.join() for x in ths]; assert not errs, errs[:2]
        stuck.close(); assert wait_for(lambda: not alive(M.mark + "1"))

        # More than the window allows: only that stream suffers.
        s = M.connect(); s.send(REQUEST, {"op": "exec", "argv": ["sleep", M.mark + "2"]}); s.credit = 1 << 40
        try:
            for _ in range(80):
                s.raw(STDIN, b"s" * 65536)
        except OSError:
            pass
        r = collect(s); assert "unacknowledged" in r.error, r.error
        eq(sh(M.connect, "echo ok").out, b"ok\n"); assert wait_for(lambda: not alive(M.mark + "2"))

        # Garbage.
        s = M.connect(); s.send(REQUEST, {"op": "exec", "argv": ["sleep", M.mark + "3"]})
        assert wait_for(lambda: alive(M.mark + "3"))
        M.link.write(b"kernel: \xfe hello \xfe\xc1 panic\r\n" * 3)
        assert b"lost sync" in M.link.wait_link(ERROR); eq(s.recv(), None); assert wait_for(lambda: not alive(M.mark + "3"))
        eq(sh(M.connect, "echo ok").out, b"ok\n")
        rng = random.Random(2)
        for i in range(A.fuzz // 4):
            M.link.write(mutate(rng, b"".join(MAGIC + struct.pack(">I", rng.randrange(900000, 900004)) + f for f in (
                frame(REQUEST, mutate(rng, SEEDS[1])), frame(STDIN, b"abc"), frame(SIGNAL, {"signal": 9}), frame(CLOSE)))))
        M.link.write(b"\0" * 300000 + MAGIC + b"\0\0\0\0" + frame(CLOSE)); time.sleep(0.5); M.link.link = []
        M.link.write(MAGIC + b"\0\0\0\0" + frame(CLOSE)); M.link.wait_link(CLOSE)
        eq(sh(M.connect, "echo ok").out, b"ok\n")

        # The device goes and comes back.
        s = M.connect(); s.send(REQUEST, {"op": "exec", "argv": ["sleep", M.mark + "4"]})
        assert wait_for(lambda: alive(M.mark + "4"))
        M.plug(); assert wait_for(lambda: not alive(M.mark + "4")); eq(sh(M.connect, "echo ok").out, b"ok\n")
        left = lambda: subprocess.run(["ps", "-o", "pid=,stat=,args=", "--ppid", str(M.p.pid)] if LINUX else ["pgrep", "-lP", str(M.p.pid)],
                                      capture_output=True, text=True).stdout
        assert wait_for(lambda: not left()), left()
        eq(M.p.poll(), None)
    finally:
        M.p.terminate(); M.p.wait()


def bench(A):
    def ms(v):
        v.sort(); return "best %.3f ms, median %.3f ms, p95 %.3f ms" % (v[0] * 1e3, v[len(v) // 2] * 1e3, v[len(v) * 95 // 100] * 1e3)
    for name, kw in (("exec /bin/true", {}), ("exec /bin/true, user 1:1 (fork)", {"user": "1:1", "cwd": "/"}),
                     ("exec /bin/true, tty (fork)", {"tty": True})):
        v = []
        for _ in range(500):
            t = time.perf_counter(); run(A.connect, ["/bin/true"], stdin=None, **kw); v.append(time.perf_counter() - t)
        print("%-34s %s" % (name, ms(v)))
    v = []
    for _ in range(500):
        t = time.perf_counter(); subprocess.run(["/bin/true"], capture_output=True); v.append(time.perf_counter() - t)
    print("%-34s %s" % ("python subprocess.run, no agent", ms(v)))
    v = []
    for _ in range(500):
        t = time.perf_counter(); c = A.connect(); c.send(REQUEST, {"op": "ping"}); c.recv(); v.append(time.perf_counter() - t); c.close()
    print("%-34s %s" % ("ping", ms(v)))


class Agent:
    def __init__(self, cmd, bulk, fuzz):
        self.cmd, self.bulk, self.fuzz = cmd, bulk << 20, fuzz
        self.d = tempfile.TemporaryDirectory(); self.path = self.d.name + "/s"
        self.p = subprocess.Popen(cmd + ["--no-vsock", "--unix", self.path])
        assert wait_for(lambda: os.path.exists(self.path)); time.sleep(0.1)
        if LINUX:
            self.base_fds = len(os.listdir("/proc/%d/fd" % self.p.pid))
            self.base_threads = len(os.listdir("/proc/%d/task" % self.p.pid))

    def connect(self):
        return Conn(self.path)


def main():
    ap = argparse.ArgumentParser(); ap.add_argument("agent"); ap.add_argument("-k", default="")
    ap.add_argument("--bench", action="store_true"); ap.add_argument("--bulk", type=int, default=200)
    ap.add_argument("--fuzz", type=int, default=2000)
    a = ap.parse_args()
    A = Agent(shlex.split(a.agent), a.bulk, a.fuzz); failed = 0
    if a.bench:
        bench(A); A.p.terminate(); return
    for name, t in list(globals().items()):
        if not name.startswith("t_") or (a.k and a.k not in name and name != "t_no_leaks"):
            continue
        t0 = time.time()
        try:
            t(A); print("ok   %s (%.2f s)" % (name[2:], time.time() - t0), flush=True)
        except BaseException as e:
            failed += 1
            if isinstance(e, KeyboardInterrupt):
                raise
            import traceback; traceback.print_exc(); print("FAIL %s" % name[2:], flush=True)
        if A.p.poll() is not None:
            print("FAIL the agent died: %s" % A.p.returncode); sys.exit(1)
    A.p.terminate(); eq(A.p.wait(), -15)
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
