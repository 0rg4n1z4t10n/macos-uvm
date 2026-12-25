#!/usr/bin/env python3
"""Host client for the agent in a uvm-vmm guest (vmm/guest/agent.c).

  uvmctl.py [TRANSPORT] [--wait SECONDS] COMMAND ...

Transports:
  --vsock VMDIR     the VMM's vsock socket VMDIR/vsock/connect (default; VMDIR is
                    $VMDIR or $OUT/vm or out/vm), guest port --port (7070).
                    For a VM without vsock VMDIR/vsock/line takes its place, see --stream
  --unix PATH       a Unix socket where each connection is one agent connection
  --stream PATH     one byte stream shared by all operations, with mux framing:
                    a Unix socket, a tty or pty, or WRITE,READ (two FIFOs, or a
                    FIFO and a log file that is followed from its end), or the file
                    behind the guest's line disk ("uvmctl.py line PATH" makes one).
                    Only one process may use a stream at a time; for a line the
                    others wait.

Commands:
  ping [-n COUNT]                     the agent's information, and the round trip time
  shutdown                            tell the guest to halt; it does so after the answer
  exec [-i] [-t] [-u USER] [-w DIR] [-e K=V]... [--timeout SECONDS] -- ARGV...
                                      -i passes standard input, -t gives the command a
                                      terminal. Exits with the command's exit code
  put [-m MODE] LOCAL REMOTE          copy a file into the guest (LOCAL - is stdin)
  get REMOTE LOCAL                    copy a file out of the guest (LOCAL - is stdout)
  wait-ready [--ready-port PORT] [--t0 FILE] [--timeout SECONDS] [--count N] [-- COMMAND]
                                      listen for the guest's connection to that host
                                      vsock port (7071; the agent's --ready PORT) and
                                      print each JSON line it sends with the host's
                                      time, and seconds since the time in FILE. Start it
                                      before the VM. With --stream: the line the agent
                                      sends when it opens its end of the stream. COMMAND then
                                      runs at once, and a second line says how that went
  line PATH                           make the file for a line disk (vmm/guest/agent_line.c), before the VM starts
  proxy [PORT]                        connect stdin and stdout to a guest vsock port, as
                                      ssh -o ProxyCommand='uvmctl.py --vsock DIR proxy 22'

--wait retries until the agent answers a ping, then runs the command once.
uvmctl's own failures exit with 255 (124 for a time limit).
"""
import argparse, collections, errno, fcntl, json, os, random, re, select, selectors
import signal, socket, stat, struct, sys, termios, threading, time, tty

REQUEST, STDIN, STDIN_CLOSE, STDOUT, STDERR, EXIT, RESIZE, ERROR, SIGNAL, RESPONSE, ACK, CLOSE = range(1, 13)
AGENT_PORT = 7070
READY_PORT = 7071
MAX_FRAME = 16 << 20
MUX_MAGIC = b"\xfe\xc1"
MUX_WINDOW = 64 << 10  # the agent takes 256 KB, but what is on its way delays every other stream
MUX_PAYLOAD = 64 << 10
CONNECT_TIMEOUT = 5.0


class Failure(Exception):
    pass


class TimedOut(Failure):
    pass


class Closed(Failure):
    pass


class AgentError(Failure):
    def __init__(self, message, status=None):
        super().__init__(message)
        self.status = status


def after(seconds):
    return None if seconds is None else time.monotonic() + seconds


def left(deadline):
    if deadline is None:
        return None
    s = deadline - time.monotonic()
    if s <= 0:
        raise TimedOut("timed out")
    return s


def write_all(fd, data, deadline=None):
    view = memoryview(data)
    while view:
        try:
            view = view[os.write(fd, view):]
        except BlockingIOError:
            select.select([], [fd], [], left(deadline))
        except OSError as e:
            raise Closed("connection closed (%s)" % e.strerror)


def read_some(fd, deadline=None, size=1 << 18):
    """b"" at the end of the stream."""
    while True:
        if not select.select([fd], [], [], left(deadline))[0]:
            continue
        try:
            return os.read(fd, size)
        except BlockingIOError:
            continue
        except OSError as e:
            if e.errno in (errno.ECONNRESET, errno.EIO):
                return b""
            raise


def frame(kind, payload=b""):
    if not isinstance(payload, (bytes, bytearray, memoryview)):
        payload = json.dumps(payload).encode()
    return struct.pack(">BI", kind, len(payload)) + payload


def socket_path(path):
    if len(os.fsencode(path)) > 103:
        path = min(path, os.path.relpath(path), key=len)
        if len(os.fsencode(path)) > 103:
            raise Failure("socket path too long: %s" % path)
    return path


def unix_connect(path, deadline):
    path = socket_path(path)
    while True:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        try:
            s.settimeout(left(deadline))
            s.connect(path)
            s.setblocking(False)
            return s
        except BlockingIOError:
            s.close()
            time.sleep(min(0.005, left(deadline)))
        except OSError as e:
            s.close()
            raise Closed("cannot connect to %s: %s" % (path, e.strerror or e))
        except BaseException:
            s.close()
            raise


def widen(sock):
    """macOS gives a Unix socket 8 KB of buffer."""
    for option in (socket.SO_SNDBUF, socket.SO_RCVBUF):
        try:
            sock.setsockopt(socket.SOL_SOCKET, option, 1 << 18)
        except OSError:
            pass
    return sock


class SocketConn:
    chunk = 1 << 16

    def __init__(self, sock):
        self.sock = sock
        self.buf = bytearray()
        self.lock = threading.Lock()
        self.last_rx = time.monotonic()

    def send(self, kind, payload=b"", deadline=None):
        if not self.lock.acquire(timeout=-1 if deadline is None else left(deadline)):
            raise TimedOut("timed out")
        try:
            write_all(self.sock.fileno(), frame(kind, payload), deadline)
        finally:
            self.lock.release()

    def recv(self, deadline=None):
        """One (type, payload), or None at the end of the stream."""
        while True:
            if len(self.buf) >= 5:
                kind, size = struct.unpack_from(">BI", self.buf)
                if size > MAX_FRAME or not REQUEST <= kind <= RESPONSE:
                    raise Failure("not the agent's protocol: %r" % bytes(self.buf[:16]))
                if len(self.buf) >= 5 + size:
                    payload = bytes(memoryview(self.buf)[5:5 + size])
                    del self.buf[:5 + size]
                    return kind, payload
            data = read_some(self.sock.fileno(), deadline)
            if not data:
                if self.buf:
                    raise Closed("agent connection closed in the middle of a frame")
                return None
            self.last_rx = time.monotonic()
            self.buf += data

    def close(self):
        try:
            self.sock.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
        with self.lock:
            self.sock.close()


class UnixEndpoint:
    def __init__(self, path):
        self.path = path

    def connect(self, deadline):
        return SocketConn(self.raw(None, deadline))

    def raw(self, port, deadline):
        return widen(unix_connect(self.path, deadline))

    def close(self):
        pass


class VsockEndpoint:
    def __init__(self, vmdir, port=AGENT_PORT, cid=3):
        self.path, self.port, self.cid = os.path.join(vmdir, "vsock", "connect"), port, cid

    def raw(self, port, deadline):
        s = widen(unix_connect(self.path, deadline))
        try:
            write_all(s.fileno(), b"%08x.%08x\n" % (self.cid, port), deadline)
        except BaseException:
            s.close()
            raise
        return s

    def connect(self, deadline):
        return SocketConn(self.raw(self.port, deadline))

    def close(self):
        pass


class MuxConn:
    chunk = 4096

    def __init__(self, stream, ident):
        self.stream, self.ident = stream, ident
        self.frames = collections.deque()
        self.unacked = 0
        self.ended = False
        self.why = None

    @property
    def last_rx(self):
        return self.stream.last_rx

    def send(self, kind, payload=b"", deadline=None):
        data = frame(kind, payload)
        if kind == STDIN:
            size = len(payload)
            self.stream.until(lambda: self.ended or self.unacked + size <= MUX_WINDOW, deadline)
            with self.stream.cond:
                self.unacked += size
        if self.ended:
            raise Closed(self.why or "the agent has closed the stream")
        self.stream.send(self.ident, data, deadline)

    def recv(self, deadline=None):
        if self.stream.until(lambda: self.frames or self.ended, deadline) and self.frames:
            return self.frames.popleft()
        return None

    def close(self):
        self.stream.forget(self)


class DiskLine:
    """The host's end of vmm/guest/agent_line.c: a byte stream each way in a file that is a disk of the guest's."""

    MAGIC, BLOCK, RING = b"uvm-line 1\n", 4096, 256 << 10
    TO_GUEST, TO_HOST, SIZE = 64 << 10, (64 << 10) + RING, 1 << 20

    @classmethod
    def make(cls, path):
        with open(path + ".new", "wb") as f:
            f.write(cls.MAGIC)
            f.truncate(cls.SIZE)
        with open(path + ".lock", "a"):
            pass
        os.replace(path + ".new", path)

    @classmethod
    def at(cls, path):
        try:
            with open(path, "rb") as f:
                return stat.S_ISREG(os.fstat(f.fileno()).st_mode) and f.read(len(cls.MAGIC)) == cls.MAGIC
        except OSError:
            return False

    def __init__(self, path):
        self.path = path
        self.lock = os.open(path + ".lock", os.O_RDONLY)
        try:
            fcntl.flock(self.lock, fcntl.LOCK_EX)
            self.fd = os.open(path, os.O_RDWR)
        except BaseException:
            os.close(self.lock)
            raise
        self.put_, self.got = self.counts(1)

    def counts(self, block):
        return struct.unpack("<QQ", os.pread(self.fd, 16, block * self.BLOCK))

    def write(self, data):
        """How much of it there was room for."""
        at = self.put_ % self.RING
        n = min(len(data), self.RING - (self.put_ - self.counts(2)[1]), self.RING - at)
        if n > 0:
            os.pwrite(self.fd, data[:n], self.TO_GUEST + at)
            self.put_ += n
            os.pwrite(self.fd, struct.pack("<Q", self.put_), self.BLOCK)
        return max(n, 0)

    def read(self):
        at = self.got % self.RING
        n = min(self.counts(2)[0] - self.got, self.RING - at)
        if n <= 0:
            return b""
        data = os.pread(self.fd, n, self.TO_HOST + at)
        self.got += len(data)
        os.pwrite(self.fd, struct.pack("<Q", self.got), self.BLOCK + 8)
        return data

    def quiet(self):
        """Nobody in the guest has said anything yet."""
        return not self.counts(2)[0]

    def replaced(self):
        try:
            return os.stat(self.path).st_ino != os.fstat(self.fd).st_ino
        except OSError:
            return True

    def close(self):
        os.close(self.fd)
        os.close(self.lock)


class StreamEndpoint:
    """See vmm/guest/agent_mux.c for the protocol. Whichever thread waits for
    something and finds nobody else reading does the reading for all, so a round
    trip costs no thread switch."""

    STALL = 2.0

    def __init__(self, path):
        self.sock = self.line = None
        self.follow = False
        self.lock = threading.Lock()
        self.linking = threading.Lock()
        self.cond = threading.Condition()
        self.pumping = self.dead = self.linked = False
        self.conns = {}
        self.buf = bytearray()
        self.unsent = b""
        self.skipped = 0
        self.hello = None
        self.last_rx = time.monotonic()
        self.next_id = random.getrandbits(30)
        try:
            if "," in path and not os.path.exists(path):
                w, r = path.split(",", 1)
                self.rfd = os.open(r, os.O_RDONLY | os.O_NONBLOCK | os.O_NOCTTY)
                mode = os.fstat(self.rfd).st_mode
                self.follow = stat.S_ISREG(mode) or stat.S_ISFIFO(mode)
                if stat.S_ISREG(mode):
                    os.lseek(self.rfd, 0, os.SEEK_END)
                self.wfd = os.open(w, os.O_WRONLY | os.O_NONBLOCK | os.O_NOCTTY)
            elif stat.S_ISSOCK(os.stat(path).st_mode):
                self.sock = unix_connect(path, after(CONNECT_TIMEOUT))
                self.rfd = self.wfd = self.sock.fileno()
            elif DiskLine.at(path):
                self.line = DiskLine(path)
                self.rfd = self.wfd = self.line.fd
            else:
                self.rfd = self.wfd = os.open(path, os.O_RDWR | os.O_NONBLOCK | os.O_NOCTTY)
            for fd in {self.rfd, self.wfd}:
                if os.isatty(fd):
                    tty.setraw(fd, termios.TCSANOW)
        except OSError as e:
            raise Closed("cannot open %s: %s" % (path, e.strerror))

    def link(self, deadline):
        """Close what an earlier client left open. The agent may still wait for the
        rest of a frame that client began; the filler ends it."""
        with self.linking:
            self.link_locked(deadline)

    def link_locked(self, deadline):
        attempt = 0
        while self.line and self.line.quiet():
            time.sleep(min(0.002, left(deadline)))
        while not self.linked:
            filler = b"" if attempt < 2 else bytes(MUX_PAYLOAD if attempt % 4 == 3 else 4200)
            attempt += 1
            self.send(0, frame(CLOSE), deadline, filler)
            try:
                hello = self.hello
                self.until(lambda: self.linked or self.hello is not hello, min(deadline, after(0.5)))
            except TimedOut:
                left(deadline)

    def connect(self, deadline):
        if not self.linked:
            self.link(deadline or after(CONNECT_TIMEOUT))
        with self.cond:
            if self.dead:
                raise Closed("stream closed")
            self.next_id = self.next_id % 0x7fffffff + 1
            conn = self.conns[self.next_id] = MuxConn(self, self.next_id)
        return conn

    def raw(self, port, deadline):
        raise Failure("a stream has no ports")

    def forget(self, conn):
        with self.cond:
            tell = self.conns.pop(conn.ident, None) and not conn.ended and not self.dead
            conn.ended = True
            self.cond.notify_all()
        if tell:
            try:
                self.send(conn.ident, frame(CLOSE), after(1))
            except Failure:
                pass

    def send(self, ident, data, deadline, before=b""):
        if not self.lock.acquire(timeout=-1 if deadline is None else left(deadline)):
            raise TimedOut("timed out")
        try:
            view = memoryview(b"".join((self.unsent, before, MUX_MAGIC, struct.pack(">I", ident), data)))
            self.unsent = b""
            while view:
                try:
                    if self.line:
                        n = self.line.write(view)
                        view = view[n:]
                        if not n:
                            raise BlockingIOError
                    else:
                        view = view[os.write(self.wfd, view):]
                except BlockingIOError:
                    if self.line:
                        try:
                            time.sleep(min(0.0005, left(deadline) or 1))
                        except TimedOut:
                            self.unsent = bytes(view)
                            raise
                        continue
                    try:
                        select.select([], [self.wfd], [], left(deadline))
                    except TimedOut:
                        self.unsent = bytes(view)
                        raise
                except OSError as e:
                    raise Closed("stream closed (%s)" % e.strerror)
        finally:
            self.lock.release()

    def until(self, ready, deadline):
        """Reads the stream until ready() or its end."""
        while True:
            with self.cond:
                while self.pumping and not self.dead and not ready():
                    self.cond.wait(left(deadline))
                if ready():
                    return True
                if self.dead:
                    return False
                self.pumping = True
            data = None
            try:
                data = self.read(deadline)
            finally:
                with self.cond:
                    self.pumping = False
                    if data:
                        self.last_rx = time.monotonic()
                        self.buf += data
                        self.parse()
                    elif data == b"":
                        self.dead = True
                        self.end_all("the stream ended")
                    self.cond.notify_all()

    def read(self, deadline):
        """b"" at the end, None when a partial frame had to be given up."""
        stall = self.last_rx + self.STALL if self.buf else None
        while True:
            until = min((t for t in (deadline, stall) if t is not None), default=None)
            try:
                if self.line:
                    data = self.line.read()
                elif not self.follow:
                    return read_some(self.rfd, until)
                else:
                    data = os.read(self.rfd, 1 << 18)
                if data:
                    return data
                time.sleep(min(0.0005, left(until) or 1))
            except BlockingIOError:
                time.sleep(0.0005)
            except TimedOut:
                left(deadline)
            if stall is not None and time.monotonic() >= stall:
                with self.cond:
                    del self.buf[:1]
                    self.parse()
                return None

    def end_all(self, why):
        for conn in self.conns.values():
            if not conn.ended:
                conn.ended, conn.why = True, why

    def parse(self):
        buf = self.buf
        at = 0
        while True:
            found = buf.find(MUX_MAGIC, at)
            if found < 0:
                found = max(at, len(buf) - (buf[-1:] == MUX_MAGIC[:1]))
            self.skip(found - at)
            at = found
            if len(buf) - at < 11:
                break
            ident, kind, size = struct.unpack_from(">IBI", buf, at + 2)
            if not REQUEST <= kind <= CLOSE or size > MUX_PAYLOAD:
                self.skip(1)
                at += 1
                continue
            if len(buf) - at < 11 + size:
                break
            self.deliver(ident, kind, bytes(memoryview(buf)[at + 11:at + 11 + size]))
            at += 11 + size
        del buf[:at]

    def skip(self, count):
        if self.linked:
            self.skipped += count

    def deliver(self, ident, kind, payload):
        if ident == 0:
            if kind == CLOSE:
                self.linked = True
            elif kind == RESPONSE:
                self.hello = payload
                self.linked = False
                self.end_all("the agent opened the stream again")
            elif kind == ERROR:
                self.end_all("the agent says: " + payload.decode("utf-8", "replace"))
            return
        conn = self.conns.get(ident)
        if not conn:
            return
        if kind == CLOSE:
            conn.ended = True
        elif kind == ACK and len(payload) == 4:
            conn.unacked -= struct.unpack(">I", payload)[0]
        else:
            conn.frames.append((kind, payload))

    def close(self):
        with self.cond:
            self.dead = True
            self.end_all("closed")
            self.cond.notify_all()
        if self.line:
            self.line.close()
        elif self.sock:
            self.sock.close()
        else:
            for fd in {self.rfd, self.wfd}:
                os.close(fd)


def request(op, **fields):
    r = {"op": op, "argv": [], "env": {}, "tty": False, "rows": 24, "cols": 80}
    r.update((k, v) for k, v in fields.items() if v is not None)
    return r


def ping(ep, timeout=CONNECT_TIMEOUT, op="ping"):
    deadline = after(timeout)
    conn = ep.connect(deadline)
    try:
        conn.send(REQUEST, request(op), deadline)
        got = conn.recv(deadline)
        if not got:
            raise Closed(getattr(conn, "why", None) or "nobody is listening in the guest (connection closed without an answer)")
        if got[0] == ERROR:
            raise AgentError(got[1].decode("utf-8", "replace"))
        if got[0] != RESPONSE:
            raise Failure("unexpected answer to a %s (frame type %d)" % (op, got[0]))
        return json.loads(got[1])
    finally:
        conn.close()


def wait_ping(ep, seconds, attempt=1.0):
    """Ping until an answer comes, the time is over or the stream ends."""
    deadline = after(seconds)
    while True:
        try:
            return ping(ep, min(attempt, max(0.05, deadline - time.monotonic())))
        except Failure:
            if time.monotonic() + 0.05 >= deadline or getattr(ep, "dead", False):
                raise
        time.sleep(0.05)


class Command:
    """An operation with streams in the guest."""

    def __init__(self, ep, what, timeout=CONNECT_TIMEOUT):
        self.ep, self.op = ep, what["op"]
        self.conn = ep.connect(after(timeout))
        try:
            self.conn.send(REQUEST, what, after(timeout))
        except Closed:
            pass
        except BaseException:
            self.conn.close()
            raise
        self.status = None
        self.error = None
        self.response = None
        self.heard = False
        self.probed = 0

    def write(self, data, deadline=None):
        view = memoryview(data)
        for i in range(0, len(view), self.conn.chunk):
            self.conn.send(STDIN, view[i:i + self.conn.chunk], deadline)

    def close_stdin(self, deadline=None):
        self.conn.send(STDIN_CLOSE, b"", deadline)

    def resize(self, rows, cols):
        self.conn.send(RESIZE, {"rows": rows, "cols": cols}, after(1))

    def signal(self, number):
        self.conn.send(SIGNAL, {"signal": int(number)}, after(1))

    def read(self, deadline=None, keepalive=None):
        """(STDOUT or STDERR, bytes), or None when the command is over and
        self.status is set. With keepalive, a silent guest is pinged every
        so many seconds and given up when it no longer answers."""
        while self.status is None:
            limit = deadline
            if keepalive:
                probe = max(self.conn.last_rx, self.probed) + keepalive
                limit = probe if deadline is None else min(probe, deadline)
            try:
                got = self.conn.recv(limit)
            except TimedOut:
                if self.error:
                    raise AgentError(self.error)
                left(deadline)
                self.probe()
                continue
            if got is None:
                if self.error:
                    raise AgentError(self.error)
                if getattr(self.conn, "why", None):
                    raise Closed(self.conn.why)
                raise Closed("agent connection closed before the command finished" if self.heard else
                             "nobody is listening in the guest (connection closed without an answer)")
            self.heard = True
            kind, payload = got
            if kind in (STDOUT, STDERR):
                return got
            if kind == EXIT:
                self.status = json.loads(payload)["status"]
            elif kind == RESPONSE:
                self.response = json.loads(payload)
                if self.op == "put":
                    self.status = 0
            elif kind == ERROR:
                self.error = payload.decode("utf-8", "replace")
                deadline = min(deadline or float("inf"), after(2))
                keepalive = None
        return None

    def probe(self):
        for attempt in range(3):
            try:
                ping(self.ep)
                self.probed = time.monotonic()
                return
            except AgentError:
                self.probed = time.monotonic()
                return
            except Failure as e:
                failure = e
        raise Closed("the guest stopped answering: %s" % failure)

    def close(self):
        self.conn.close()


def position(fd):
    """The place in a regular file; None for anything else."""
    return os.lseek(fd, 0, os.SEEK_CUR) if stat.S_ISREG(os.fstat(fd).st_mode) else None


def feed(command, source):
    """Send bytes, an iterable of bytes, or a file descriptor as standard input."""
    try:
        if isinstance(source, int):
            at = position(source)
            while True:
                data = os.read(source, command.conn.chunk) if at is None else os.pread(source, command.conn.chunk, at)
                if not data:
                    break
                command.write(data)
                if at is not None:
                    at += len(data)
        elif isinstance(source, (bytes, bytearray, memoryview)):
            command.write(source)
        elif source is not None:
            for data in source:
                command.write(data)
        command.close_stdin()
    except (Failure, OSError, ValueError):
        pass


def operate(ep, what, stdin=None, stdout=None, stderr=None, timeout=None, keepalive=10, prepare=None):
    """Run an operation to its end; stdout and stderr are called with bytes."""
    deadline = after(timeout)
    command = Command(ep, what)
    try:
        if prepare:
            prepare(command)
        if stdin is None or isinstance(stdin, (bytes, bytearray)) and len(stdin) <= command.conn.chunk:
            feed(command, stdin)
        else:
            threading.Thread(target=feed, args=(command, stdin), daemon=True).start()
        while True:
            got = command.read(deadline, keepalive)
            if got is None:
                break
            sink = stdout if got[0] == STDOUT else stderr
            if sink:
                sink(got[1])
        if command.error:
            raise AgentError(command.error, command.status)
        return command
    finally:
        command.close()


def exec_request(argv, env=None, user=None, cwd=None, size=None):
    rows, cols = size or (24, 80)
    return request("exec", argv=argv, env=env or {}, user=user, cwd=cwd, tty=size is not None, rows=rows, cols=cols)


def run(ep, argv, stdin=None, stdout=None, stderr=None, timeout=None, keepalive=10, prepare=None, **how):
    """Run a command to its end and return its exit status."""
    return operate(ep, exec_request(argv, **how), stdin, stdout, stderr, timeout, keepalive, prepare).status


def lacks_operation(error):
    return bool(re.match("unknown op|expected a request frame", str(error)))


def put(ep, source, remote, mode=0o644, timeout=None):
    """source: bytes or a file descriptor."""
    again = not isinstance(source, int) or position(source) is not None
    if again or "put" in ping(ep).get("features", ()):
        try:
            operate(ep, request("put", path=remote, mode=mode), stdin=source, timeout=timeout)
            return
        except AgentError as e:
            if not again or not lacks_operation(e):
                raise
    err = bytearray()
    script = 'cat > "$1" && chmod "$2" "$1"'
    rc = run(ep, ["/bin/sh", "-c", script, "sh", remote, "%o" % mode], stdin=source, stderr=err.extend, timeout=timeout)
    if rc:
        raise Failure(err.decode("utf-8", "replace").strip() or "put failed with exit code %d" % rc)


def get(ep, remote, sink, timeout=None):
    """Returns the file's mode, or None if the agent doesn't tell."""
    try:
        size = 0

        def counted(data):
            nonlocal size
            size += len(data)
            sink(data)
        info = operate(ep, request("get", path=remote), stdout=counted, timeout=timeout).response
        if size < info["size"]:
            raise Failure("only %d of %d bytes arrived" % (size, info["size"]))
        return info["mode"]
    except AgentError as e:
        if not lacks_operation(e):
            raise
    err = bytearray()
    rc = run(ep, ["/bin/cat", remote], stdout=sink, stderr=err.extend, timeout=timeout)
    if rc:
        raise Failure(err.decode("utf-8", "replace").strip() or "get failed with exit code %d" % rc)
    return None


class ReadyListener:
    """Accepts guest connections to a host vsock port; the VMM connects to
    VMDIR/vsock/00000002.PORT for each."""

    def __init__(self, vmdir, port=READY_PORT):
        self.dir = os.path.join(vmdir, "vsock")
        self.line = os.path.join(self.dir, "line")
        self.path = os.path.join(self.dir, "%08x.%08x" % (2, port))
        self.sel = selectors.DefaultSelector()
        self.sock = None
        self.bind()

    def bind(self):
        os.makedirs(self.dir, exist_ok=True)
        path = socket_path(self.path)
        if self.sock:
            self.sel.unregister(self.sock)
            self.sock.close()
        try:
            os.unlink(path)
        except FileNotFoundError:
            pass
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.bind(path)
        self.sock.listen(16)
        self.sock.setblocking(False)
        self.inode = os.stat(path).st_ino
        self.sel.register(self.sock, selectors.EVENT_READ, None)

    def ours(self):
        try:
            return os.stat(self.path).st_ino == self.inode
        except FileNotFoundError:
            return False

    def events(self, timeout=None):
        """Yields (time connected, time of the line, line)."""
        deadline = after(timeout)
        while True:
            if DiskLine.at(self.line):
                yield from stream_events(self.line, timeout and left(deadline))
            if not self.ours():
                self.bind()
            try:
                wait = min(0.1, left(deadline) or 0.1)
            except TimedOut:
                raise TimedOut("no message from the guest in %g s" % timeout)
            for key, _ in self.sel.select(wait):
                now = time.time()
                if key.data is None:
                    try:
                        s, _ = self.sock.accept()
                    except OSError:
                        continue
                    s.setblocking(False)
                    self.sel.register(s, selectors.EVENT_READ, (now, bytearray()))
                    continue
                connected, buf = key.data
                try:
                    data = key.fileobj.recv(65536)
                except BlockingIOError:
                    continue
                except OSError:
                    data = b""
                buf += data
                while b"\n" in buf:
                    line, rest = bytes(buf).split(b"\n", 1)
                    buf[:] = rest
                    yield connected, now, line.decode("utf-8", "replace")
                if not data or len(buf) > 1 << 20:
                    if buf and not data:
                        yield connected, now, buf.decode("utf-8", "replace")
                    self.sel.unregister(key.fileobj)
                    key.fileobj.close()

    def close(self):
        for key in list(self.sel.get_map().values()):
            key.fileobj.close()
        self.sel.close()
        try:
            if self.ours():
                os.unlink(self.path)
        except OSError:
            pass


def window(fd):
    rows, cols = struct.unpack("HHHH", fcntl.ioctl(fd, termios.TIOCGWINSZ, b"\0" * 8))[:2]
    return (rows, cols) if rows and cols else (24, 80)


def cmd_ping(ep, a):
    for i in range(a.count):
        start = time.monotonic()
        info = ping(ep)
        print(json.dumps(info), "%.3f ms" % ((time.monotonic() - start) * 1e3), flush=True)
    return 0


def cmd_shutdown(ep, a):
    ping(ep, op="shutdown")
    return 0


def cmd_exec(ep, a):
    env = {}
    for item in a.env:
        k, eq, v = item.partition("=")
        if eq or k in os.environ:
            env[k] = v if eq else os.environ[k]
    if not a.argv and not a.tty:
        raise Failure("exec needs a command, or -t for a login shell")
    raw = a.tty and a.interactive and os.isatty(0)
    size = (window(0) if raw else (24, 80)) if a.tty else None
    saved = termios.tcgetattr(0) if raw else None
    restore = []

    def prepare(command):
        def quit_by(number, _):
            raise SystemExit(128 + number)

        def forward(number, _):
            signal.signal(number, quit_by)
            try:
                command.signal(number)
            except Failure:
                quit_by(number, _)

        def resized(number, _):
            try:
                command.resize(*window(0))
            except (Failure, OSError):
                pass

        for number in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
            restore.append((number, signal.signal(number, quit_by if raw else forward)))
        if raw:
            tty.setraw(0, termios.TCSANOW)
            restore.append((signal.SIGWINCH, signal.signal(signal.SIGWINCH, resized)))
            if window(0) != size:
                resized(None, None)

    try:
        return run(ep, a.argv, stdin=0 if a.interactive else None,
                   stdout=lambda b: write_all(1, b), stderr=lambda b: write_all(2, b),
                   timeout=a.timeout, keepalive=a.keepalive, prepare=prepare,
                   env=env, user=a.user, cwd=a.cwd, size=size)
    finally:
        if saved:
            termios.tcsetattr(0, termios.TCSADRAIN, saved)
        for number, handler in restore:
            signal.signal(number, handler)


def cmd_put(ep, a):
    if a.local == "-":
        put(ep, 0, a.remote, a.mode or 0o644, a.timeout)
    else:
        with open(a.local, "rb") as f:
            put(ep, f.fileno(), a.remote, a.mode or stat.S_IMODE(os.fstat(f.fileno()).st_mode), a.timeout)
    return 0


def cmd_get(ep, a):
    if a.local == "-":
        get(ep, a.remote, lambda b: write_all(1, b), a.timeout)
        return 0
    part = a.local + ".part"
    try:
        with open(part, "wb") as f:
            mode = get(ep, a.remote, f.write, a.timeout)
            if mode is not None:
                os.fchmod(f.fileno(), mode)
        os.replace(part, a.local)
    finally:
        if os.path.exists(part):
            os.unlink(part)
    return 0


def cmd_proxy(ep, a):
    s = ep.raw(a.port_number, after(CONNECT_TIMEOUT))
    fd = s.fileno()

    def outward():
        try:
            while True:
                data = os.read(0, 1 << 16)
                if not data:
                    break
                write_all(fd, data)
            s.shutdown(socket.SHUT_WR)
        except (Failure, OSError):
            pass

    threading.Thread(target=outward, daemon=True).start()
    seen = False
    while True:
        data = read_some(fd)
        if not data:
            break
        seen = True
        write_all(1, data)
    if not seen:
        raise Closed("nobody is listening on guest port %d" % a.port_number)
    return 0


def stream_events(path, timeout):
    """The agent's first words on a stream, each time it opens its end."""
    deadline = after(timeout)
    ep = None
    seen = None
    try:
        while True:
            try:
                if ep is None or ep.dead:
                    ep = StreamEndpoint(path)
                    seen = None
                if ep.until(lambda: ep.hello is not seen, min(deadline or float("inf"), after(0.5)) if ep.line else deadline):
                    seen = ep.hello
                    now = time.time()
                    yield now, now, seen.decode("utf-8", "replace")
            except TimedOut:
                if not (ep and ep.line):
                    raise
                left(deadline)
                if ep.line.replaced():
                    ep.close()
                elif seen is None and not ep.line.quiet():
                    # Someone else may have read its first words.
                    try:
                        said = json.dumps(dict(ping(ep, 0.5), event="ready"))
                        now = time.time()
                        yield now, now, said
                        seen = ep.hello
                    except Failure:
                        left(deadline)
            except Closed:
                pass
            try:
                time.sleep(min(0.02, left(deadline) or 1))
            except TimedOut:
                raise TimedOut("no message from the guest in %g s" % timeout)
    finally:
        if ep:
            ep.close()


def first_command(a, t0):
    """The command after --, from this program, so that no other has to be started for it."""
    asked = time.time()
    status = run(endpoint(a), a.argv, stderr=lambda b: write_all(2, b), timeout=60)
    out = {"command_ms": round(1000 * (time.time() - asked), 1), "status": status}
    if t0:
        out["t"] = round(time.time() - t0, 4)
    print(json.dumps(out), flush=True)
    return status


def cmd_wait_ready(a):
    started, t0 = time.time(), None
    listener = None if a.stream else ReadyListener(a.vsock, a.ready_port)
    events = listener.events(a.timeout) if listener else stream_events(a.stream, a.timeout)
    try:
        for n, (connected, at, line) in enumerate(events, 1):
            out = {"host_time": round(at, 6)}
            if a.t0:
                try:
                    with open(a.t0) as f:
                        t0 = float(f.read())
                    out["t"], out["t_connected"] = round(at - t0, 4), round(connected - t0, 4)
                    if t0 < started - 1:
                        out["warning"] = "the time in %s is from before wait-ready started" % a.t0
                except (OSError, ValueError) as e:
                    out["warning"] = "no start time: %s" % e
            try:
                out["guest"] = json.loads(line)
            except ValueError:
                out["guest"] = line
            print(json.dumps(out), flush=True)
            if n >= a.count:
                events.close()
                return first_command(a, t0) if a.argv else 0
    finally:
        if listener:
            listener.close()


def add_transport(ap):
    env = os.environ
    where = ap.add_mutually_exclusive_group()
    where.add_argument("--vsock", metavar="VMDIR", default=env.get("VMDIR") or os.path.join(env.get("OUT", "out"), "vm"))
    where.add_argument("--unix", metavar="PATH")
    where.add_argument("--stream", metavar="PATH")
    ap.add_argument("--port", type=int, default=AGENT_PORT, help="the agent's vsock port")


def endpoint(a):
    if a.unix:
        return UnixEndpoint(a.unix)
    if a.stream:
        return StreamEndpoint(a.stream)
    line = os.path.join(a.vsock, "vsock", "line")
    return StreamEndpoint(line) if DiskLine.at(line) else VsockEndpoint(a.vsock, a.port)


def main(args):
    argv = None
    if "--" in args:
        at = args.index("--")
        args, argv = args[:at], args[at + 1:]
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    add_transport(ap)
    ap.add_argument("--wait", type=float, metavar="SECONDS")
    sub = ap.add_subparsers(dest="command", required=True)
    p = sub.add_parser("ping")
    p.add_argument("-n", "--count", type=int, default=1)
    sub.add_parser("shutdown")
    p = sub.add_parser("exec")
    p.add_argument("-i", "--interactive", action="store_true")
    p.add_argument("-t", "--tty", action="store_true")
    p.add_argument("-u", "--user")
    p.add_argument("-w", "--cwd")
    p.add_argument("-e", "--env", action="append", default=[], metavar="K=V")
    p.add_argument("--timeout", type=float)
    p.add_argument("--keepalive", type=float, default=10, help="seconds of silence before the guest is pinged (0: never)")
    p.add_argument("argv", nargs="*")
    p = sub.add_parser("put")
    p.add_argument("-m", "--mode", type=lambda s: int(s, 8))
    p.add_argument("--timeout", type=float)
    p.add_argument("local")
    p.add_argument("remote")
    p = sub.add_parser("get")
    p.add_argument("--timeout", type=float)
    p.add_argument("remote")
    p.add_argument("local")
    p = sub.add_parser("wait-ready")
    p.add_argument("--ready-port", type=int, default=READY_PORT)
    p.add_argument("--t0", metavar="FILE")
    p.add_argument("--timeout", type=float, default=600)
    p.add_argument("--count", type=int, default=1)
    p.add_argument("argv", nargs="*", help="a command to run as soon as the guest is ready")
    p = sub.add_parser("line")
    p.add_argument("path")
    p = sub.add_parser("proxy")
    p.add_argument("port_number", type=int, nargs="?", default=22, metavar="PORT")
    a = ap.parse_args(args)
    if argv is not None:
        if a.command not in ("exec", "wait-ready") or a.argv:
            ap.error("-- goes before the command of exec or wait-ready")
        a.argv = argv
    try:
        if a.command == "line":
            DiskLine.make(a.path)
            return 0
        if a.command == "wait-ready":
            if a.unix:
                raise Failure("wait-ready needs --vsock or --stream")
            return cmd_wait_ready(a)
        if a.wait:
            stop = after(a.wait)
            while True:
                ep = None
                try:
                    ep = endpoint(a)
                    if a.command != "proxy":
                        wait_ping(ep, max(0.05, stop - time.monotonic()))
                    break
                except Failure:
                    if ep:
                        ep.close()
                    if time.monotonic() + 0.05 >= stop:
                        raise
                    time.sleep(0.05)
        else:
            ep = endpoint(a)
        try:
            return {"ping": cmd_ping, "shutdown": cmd_shutdown, "exec": cmd_exec, "put": cmd_put, "get": cmd_get,
                    "proxy": cmd_proxy}[a.command](ep, a)
        finally:
            if getattr(ep, "skipped", 0):
                print("uvmctl: %d bytes on the stream were not the agent's; output may be damaged" % ep.skipped,
                      file=sys.stderr)
    except TimedOut as e:
        print("uvmctl: %s" % e, file=sys.stderr)
        return 124
    except AgentError as e:
        print("uvmctl: %s" % e, file=sys.stderr)
        return 255 if e.status is None else e.status
    except Failure as e:
        print("uvmctl: %s" % e, file=sys.stderr)
        return 255


if __name__ == "__main__":
    begun = time.time()
    code = main(sys.argv[1:])
    if os.environ.get("UVMCTL_TIMES"):
        with open(os.environ["UVMCTL_TIMES"], "a") as f:
            f.write("python %.6f\nend %.6f\n" % (begun, time.time()))
    sys.stdout.flush()
    os._exit(code)
