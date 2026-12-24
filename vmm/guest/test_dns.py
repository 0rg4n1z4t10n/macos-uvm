#!/usr/bin/env python3
"""
Tests of dns.c with a fake DNS server (Linux). The tests in class Apple use Apple's own client
library, compiled in a temporary directory from an mDNSResponder checkout named by MDNSRESPONDER
(default /tmp/ref/mDNSResponder); without one they are skipped.
"""
import array, collections, os, random, re, socket, struct, subprocess, sys, tempfile, threading, time, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
TMP = tempfile.mkdtemp(prefix="test_dns")
SRC = os.environ.get("MDNSRESPONDER", "/tmp/ref/mDNSResponder")
BIN, CLIENT = os.path.join(TMP, "dns_test"), os.path.join(TMP, "client")
CC = os.environ.get("CC", "gcc")
A, CNAME, SOA, PTR, MX, TXT, AAAA, SRV = 1, 5, 6, 12, 15, 16, 28, 33
NO_RECORD, TIMEOUT, UNSUPPORTED, BAD_PARAM = -65554, -65568, -65544, -65540


def wire(name):
    return b"".join(bytes([len(x)]) + x.encode() for x in name.strip(".").split(".") if x) + b"\0"


class Upstream:
    """Answers by name: see answer()."""

    def __init__(self, tcp=True, **override):
        self.override, self.seen, self.lock = override, [], threading.Lock()
        self.times = collections.Counter()
        while True:
            self.udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            self.udp.bind(("127.0.0.1", 0))
            self.port = self.udp.getsockname()[1]
            self.tcp = socket.socket()
            try:
                self.tcp.bind(("127.0.0.1", self.port))
                break
            except OSError:
                self.udp.close(), self.tcp.close()
        threading.Thread(target=self.serve_udp, daemon=True).start()
        if tcp:
            self.tcp.listen(50)
            threading.Thread(target=self.serve_tcp, daemon=True).start()
        else:
            self.tcp.close()
        self.addr = f"127.0.0.1:{self.port}"

    def count(self, name, qtype=None):
        with self.lock:
            return sum(1 for n, t, _ in self.seen if n == name and qtype in (None, t))

    def serve_udp(self):
        while True:
            try:
                q, src = self.udp.recvfrom(4096)
            except OSError:
                return
            for delay, r in self.answer(q, False):
                if delay:
                    threading.Timer(delay, self.udp.sendto, (r, src)).start()
                else:
                    self.udp.sendto(r, src)

    def serve_tcp(self):
        while True:
            try:
                c, _ = self.tcp.accept()
            except OSError:
                return
            threading.Thread(target=self.one_tcp, args=(c,), daemon=True).start()

    def one_tcp(self, c):
        with c:
            n = struct.unpack(">H", c.recv(2, socket.MSG_WAITALL))[0]
            q = c.recv(n, socket.MSG_WAITALL)
            for _, r in self.answer(q, True):
                m = struct.pack(">H", len(r)) + r
                for i in range(0, len(m), 700):
                    c.sendall(m[i:i + 700])

    def answer(self, q, tcp):
        labels, p = [], 12
        while q[p]:
            labels.append(q[p + 1:p + 1 + q[p]].decode("latin-1"))
            p += 1 + q[p]
        qtype, qclass = struct.unpack(">HH", q[p + 1:p + 5])
        question, name = q[12:p + 5], ".".join(labels).lower()
        with self.lock:
            self.seen.append((name, qtype, tcp))
            self.times[name, qtype, tcp] += 1
            nth = self.times[name, qtype, tcp]
        here, first = b"\xc0\x0c", labels[0].lower() if labels else ""

        def rr(owner, t, data, ttl=300):
            return owner + struct.pack(">HHIH", t, 1, ttl, len(data)) + data

        def msg(answers=(), authority=(), rcode=0, flags=0x8180, qid=q[:2], qu=question):
            return (qid + struct.pack(">HHHHH", flags | rcode, 1 if qu else 0, len(answers), len(authority), 0) + qu +
                    b"".join(answers) + b"".join(authority))

        def address(n=1):
            if qtype == A:
                m = re.match(r"h(\d+)$", first)
                return [rr(here, A, struct.pack(">I", 0x0a000000 + (int(m[1]) if m else i + 1))) for i in range(n)]
            if qtype == AAAA:
                return [rr(here, AAAA, bytes.fromhex("fd00") + bytes(12) + struct.pack(">H", i + 1)) for i in range(n)]
            return []

        soa = [rr(b"\xc0" + bytes([len(question) - 4 + 12 - 1]), SOA, wire("ns.test") + wire("me.test") +
                  struct.pack(">IIIII", 1, 2, 3, 4, 60))]
        none = msg((), soa)
        good = msg(address()) if address() else none
        kind = self.override.get("kind") or first.split("-")[0]

        if kind == "servfail" or (kind == "servfailonce" and nth == 1):
            return [(0, msg(rcode=2))]
        if kind == "refused":
            return [(0, msg(rcode=5, qu=b""))]
        if kind == "nx":
            return [(0, msg((), soa, rcode=3))]
        if kind == "v4only":
            return [(0, good if qtype == A else none)]
        if kind == "dead" or (kind == "drop" and nth == 1):
            return []
        if kind == "slow" or ".slow." in name:
            return [(0.2, good)]
        if kind == "cname":
            t1, t2 = wire("mid.elsewhere.test"), wire("End.elsewhere.test")
            data = address()[0][12:] if qtype in (A, AAAA) else b""
            chain = [rr(t1, CNAME, t2, 50), rr(here, CNAME, t1, 40)]
            if data and not (first.endswith("4") and qtype == AAAA):
                return [(0, msg([rr(t2, qtype, data, 30)] + chain))]
            return [(0, msg(chain, soa))]
        if kind == "follow":
            return [(0, msg([rr(here, CNAME, wire("next-1.test"))]))]
        if kind == "loop":
            return [(0, msg([rr(here, CNAME, here)]))]
        if kind == "endless":
            return [(0, msg([rr(here, CNAME, wire(f"endless-{random.random()}".replace("0.", "") + ".test"))]))]
        if kind in ("big", "bigudp"):
            if tcp:
                return [(0, msg(address(200)))]
            return [(0, msg(address(5) if kind == "bigudp" else (), flags=0x8380))]
        if kind == "spoof":
            bad = msg([rr(here, A, b"\6\6\6\6")], qid=bytes([q[0] ^ 1, q[1]]))
            other = msg([rr(here, A, b"\6\6\6\6")], qu=wire("other.test") + question[-4:])
            return [(0, bad), (0, other), (0, b""), (0, q), (0, q[:11]), (0.02, good)]
        if kind == "fuzz":
            r = bytearray(msg(address(3) + [rr(here, CNAME, b"\3www" + here)] + soa))
            for _ in range(random.randrange(8)):
                r[random.randrange(2, len(r))] = random.randrange(256)
            r = bytes(r[:random.randrange(len(r) + 1)] if random.random() < .3 else r)
            return [(0, r)] if nth < 4 else [(0, good)]
        if qtype == PTR:
            return [(0, msg([rr(here, PTR, b"\4host\3lan" + b"\0", 77)]))]
        if qtype == MX:
            return [(0, msg([rr(here, MX, b"\0\5\4mail" + here), rr(here, MX, b"\0\6" + here)]))]
        if qtype == SRV:
            return [(0, msg([rr(here, SRV, b"\0\1\0\2\0\3\3srv" + here)]))]
        if qtype == TXT:
            return [(0, msg([rr(here, TXT, b"\5hello")]))]
        return [(0, good)]


class Daemon:
    def __init__(self, *args, hosts="", resolv=None):
        self.dir = tempfile.mkdtemp(dir=TMP)
        self.path, self.hosts, self.resolv = (os.path.join(self.dir, x) for x in ("sock", "hosts", "resolv"))
        self.write(self.hosts, hosts)
        if resolv is not None:
            self.write(self.resolv, resolv)
        self.log = open(self.dir + "/log", "w+")
        self.p = subprocess.Popen([BIN, "--socket", self.path, "--hosts", self.hosts, "--resolv", self.resolv, *args],
                                  stderr=self.log)
        for _ in range(500):
            if os.path.getsize(self.dir + "/log"):
                break
            time.sleep(0.01)

    @staticmethod
    def write(path, text):
        with open(path + "~", "w") as f:
            f.write(text)
        os.rename(path + "~", path)

    def client(self, *args, timeout=60):
        r = subprocess.run([CLIENT, *map(str, args)], env={**os.environ, "DNSSD_UDS_PATH": self.path},
                           capture_output=True, text=True, timeout=timeout)
        if r.returncode:
            raise AssertionError(f"{args}: {r.returncode} {r.stderr}")
        return r.stdout

    def gai(self, *names, family=0, flags=0):
        return self.client("gai", family, flags, *names)

    def fds(self):
        return len(os.listdir(f"/proc/{self.p.pid}/fd"))

    def stop(self):
        """Ends the daemon; its leak checker's findings are a non-zero exit."""
        self.p.terminate()
        code = self.p.wait(20)
        self.log.seek(0)
        text = self.log.read()
        self.log.close()
        if code:
            raise AssertionError(f"exit {code}: {text}")


def ms(line):
    return float(re.search(r"ms=([\d.]+)", line)[1])


class Base(unittest.TestCase):
    def setUp(self):
        self.up = Upstream()
        self.d = Daemon("--upstream", self.up.addr, hosts="127.0.0.1 localhost\n::1 localhost\n10.9.8.7 box.test box # x\n")

    def tearDown(self):
        time.sleep(0.05)
        self.d.stop()


@unittest.skipUnless(os.path.exists(SRC + "/mDNSShared/dnssd_clientstub.c"), "no mDNSResponder source")
class Apple(Base):
    def test_simple(self):
        out = self.d.gai("h258.test")
        self.assertRegex(out, r"^h258.test err=0 ms=\S+ A:0 name=h258.test. 10.0.1.2 AAAA:0 name=h258.test. fd00::1\n$")
        self.assertLess(ms(out), 40)
        n = len(self.up.seen)
        self.assertLess(ms(self.d.gai("H258.test")), 15)
        self.assertEqual(len(self.up.seen), n, "the second lookup comes from the cache")
        self.assertRegex(self.d.gai("h3.test", family=4), r"A:0 name=h3.test. 10.0.0.3\n")
        self.assertRegex(self.d.gai("h3.test", family=6), r"AAAA:0 name=h3.test. fd00::1\n")

    def test_no_such_name_is_quick(self):
        out = self.d.gai("nx-1.test", "v4only.test", "servfail.test", "refused.test")
        nx, v4, sf, rf = out.splitlines()
        self.assertRegex(nx, rf"A:{NO_RECORD} AAAA:{NO_RECORD}$")
        self.assertRegex(v4, rf"A:0 name=v4only.test. 10.0.0.1 AAAA:{NO_RECORD}$")
        self.assertRegex(sf, rf"A:{NO_RECORD} AAAA:{NO_RECORD}$")
        self.assertRegex(rf, rf"A:{NO_RECORD} AAAA:{NO_RECORD}$")
        self.assertLess(ms(nx), 40)
        self.assertLess(ms(v4), 40)
        self.assertLess(ms(sf), 250)
        self.d.gai("nx-1.test", "servfail.test")
        self.assertEqual(self.up.count("nx-1.test"), 2, "a negative answer is kept")
        self.assertEqual(self.up.count("servfail.test"), 8, "a server failure isn't")

    def test_aliases(self):
        out = self.d.gai("cname.test", "cname-4.test")
        both, v4 = out.splitlines()
        self.assertRegex(both, r"A:0 alias=cname.test. alias=mid.elsewhere.test. name=End.elsewhere.test. 10.0.0.1 "
                               r"AAAA:0 alias=cname.test. alias=mid.elsewhere.test. name=End.elsewhere.test. fd00::1$")
        self.assertRegex(v4, rf"A:0 .* 10.0.0.1 AAAA:{NO_RECORD} alias=cname-4.test. alias=mid.elsewhere.test.$")
        out = self.d.client("query", 0x11000, 0, "cname.test", A, 200)
        self.assertEqual([re.search(r"flags=(\w+)", x)[1] for x in out.splitlines()[1:]], ["3", "3", "2"])
        self.assertEqual([re.search(r"ttl=(\w+)", x)[1] for x in out.splitlines()[1:]], ["40", "50", "30"])
        out = self.d.client("query", 0, 0, "cname.test", A, 100)
        self.assertEqual(out.count("record"), 1, "aliases only go to those who asked for them")
        self.assertRegex(self.d.gai("follow.test"), r"alias=follow.test. name=next-1.test. 10.0.0.1 AAAA:0 .*fd00::1$")
        for name in ("loop.test", "endless-1.test"):
            out = self.d.gai(name)
            self.assertRegex(out, rf"A:{NO_RECORD}.* AAAA:{NO_RECORD}")
            self.assertLess(ms(out), 1000)

    def test_lost_and_slow(self):
        out = self.d.gai("drop.test")
        self.assertRegex(out, r"10.0.0.1 AAAA:0 .*fd00::1")
        self.assertLess(ms(out), 260)
        self.assertGreater(ms(self.d.gai("slow.test")), 190)

    def test_dead_server_times_out(self):
        out = self.d.gai("dead.test")
        self.assertRegex(out, rf"A:{TIMEOUT} AAAA:{TIMEOUT}")
        self.assertAlmostEqual(ms(out), 10000, delta=500)

    def test_truncation(self):
        out = self.d.gai("big.test", family=4)
        self.assertEqual(out.count(" 10."), 64)
        self.assertEqual([t for n, _, t in self.up.seen if n == "big.test"], [False, True])
        out = self.d.client("query", 0x1000, 0, "big.test", AAAA, 300)
        self.assertEqual(out.count("record"), 200)

    def test_spoofed_and_broken_replies(self):
        self.assertRegex(self.d.gai("spoof.test", family=4), r"A:0 name=spoof.test. 10.0.0.1$")
        out = self.d.gai(*[f"fuzz-{i}.test" for i in range(150)], family=4)
        self.assertEqual(len(out.splitlines()), 150)
        self.assertGreater(out.count("A:0"), 75)

    def test_other_types(self):
        def data(name, t):
            return re.findall(r"type=\d+ class=1 ttl=\d+ data=(\w*)", self.d.client("query", 0x1000, 0, name, t, 100))
        self.assertEqual(data("m.test", MX), [(b"\0\5" + wire("mail.m.test")).hex(), (b"\0\6" + wire("m.test")).hex()])
        self.assertEqual(data("s.test", SRV), [(b"\0\1\0\2\0\3" + wire("srv.s.test")).hex()])
        self.assertEqual(data("t.test", TXT), [b"\5hello".hex()])
        self.assertEqual(data("5.0.0.10.in-addr.arpa", PTR), [wire("host.lan").hex()])
        self.assertEqual(data("a\\.b\\032c.test", TXT), [b"\5hello".hex()])
        self.assertEqual(self.up.seen[-1][0], "a.b c.test")

    def test_local_names(self):
        n = len(self.up.seen)
        out = self.d.gai("localhost", "box", "BOX.test", "x.localhost", socket.gethostname()).splitlines()
        self.assertRegex(out[0], r"A:0 name=localhost. 127.0.0.1 AAAA:0 name=localhost. ::1")
        self.assertRegex(out[1], rf"A:0 name=box. 10.9.8.7 AAAA:{NO_RECORD}")
        self.assertRegex(out[2], rf"A:0 name=BOX.test. 10.9.8.7 AAAA:{NO_RECORD}")
        self.assertRegex(out[3], r"127.0.0.1 .*::1")
        self.assertRegex(out[4], rf"A:0 name=\S+ 127.0.0.1 AAAA:{NO_RECORD}")
        self.assertIn(wire("box.test").hex(), self.d.client("query", 0x1000, 0, "7.8.9.10.in-addr.arpa", PTR, 50))
        self.assertIn(wire("localhost").hex(), self.d.client("query", 0x1000, 0, "1.0.0.127.in-addr.arpa", PTR, 50))
        v6 = ".".join("1" + "0" * 31) + ".ip6.arpa"
        self.assertIn(wire("localhost").hex(), self.d.client("query", 0x1000, 0, v6, PTR, 50))
        self.assertIn(f"err={NO_RECORD}", self.d.client("query", 0x1000, "0xffffffff", "h1.test", A, 50))
        self.assertEqual(len(self.up.seen), n)
        Daemon.write(self.d.hosts, "10.1.1.1 fresh.example\n")
        self.assertRegex(self.d.gai("fresh.example"), r"10.1.1.1")

    def test_unusable_ipv6(self):
        out = self.d.gai("h1.test", flags=0x8000)
        try:
            with socket.socket(socket.AF_INET6, socket.SOCK_DGRAM) as s:
                s.connect(("2001:4860:4860::8888", 53))
                usable = True
        except OSError:
            usable = False
        self.assertRegex(out, r"AAAA:0" if usable else rf"AAAA:{NO_RECORD}")
        self.assertEqual(self.up.count("h1.test", AAAA), int(usable))

    def test_get_addr_info(self):
        out = self.d.client("addrinfo", 0, 3, "cname.test", 100)
        self.assertRegex(out, r"start err=0\n(addr flags=2 if=0 err=0 name=End.elsewhere.test. (fd00::1|10.0.0.1) ttl=30\n){2}$")
        self.assertEqual(self.d.client("addrinfo", 0, 1, "nx-2.test", 100), "start err=0\n")
        self.assertIn(f"err={NO_RECORD}", self.d.client("addrinfo", 0x1000, 1, "nx-2.test", 100))
        self.assertIn(f"start err={BAD_PARAM}", self.d.client("addrinfo", 0, 7, "h1.test", 100))

    def test_other_requests(self):
        self.assertEqual(self.d.client("other"), f"version err=0 26014003\nproperty err={BAD_PARAM}\nbrowse err={UNSUPPORTED}\n"
                         f"connection err=0\nshared browse err={UNSUPPORTED}\nbad name err={BAD_PARAM}\nafter errors err=0\n"
                         "record flags=2 if=0 err=0 name=localhost. type=1 class=1 ttl=60 data=7f000001\n")

    def test_shared_connection_with_cancels(self):
        before = self.d.fds()
        self.assertEqual(self.d.client("cancel", 400, "slow.test"), "err=0 kept=200 wrong=0\n")
        time.sleep(0.1)
        self.assertEqual(self.d.fds(), before)

    def test_many_at_once(self):
        before = self.d.fds()
        out = self.d.client("threads", 100, 10, "slow.test")
        self.assertIn("good=1000 of 1000", out)
        ps = [subprocess.Popen([CLIENT, "threads", "4", "50", f"p{i}.test"], stdout=subprocess.PIPE, text=True,
                               env={**os.environ, "DNSSD_UDS_PATH": self.d.path}) for i in range(60)]
        for p in ps:
            self.assertIn("good=200 of 200", p.communicate(timeout=60)[0])
        time.sleep(0.1)
        self.assertEqual(self.d.fds(), before)


@unittest.skipUnless(os.path.exists(SRC + "/mDNSShared/dnssd_clientstub.c"), "no mDNSResponder source")
class Servers(unittest.TestCase):
    def test_failover(self):
        dead, good = Upstream(kind="dead"), Upstream()
        d = Daemon("--upstream", dead.addr, "--upstream", good.addr)
        first, second = d.gai("h1.test", "h2.test").splitlines()
        self.assertRegex(first, "10.0.0.1 .*fd00::1")
        self.assertLess(ms(first), 260)
        self.assertLess(ms(second), 40)
        self.assertEqual(dead.count("h2.test"), 0)
        d.stop()

    def test_failing_server(self):
        bad, good = Upstream(kind="servfail"), Upstream()
        d = Daemon("--upstream", bad.addr, "--upstream", good.addr)
        out = d.gai("h1.test")
        self.assertRegex(out, "10.0.0.1 .*fd00::1")
        self.assertLess(ms(out), 60)
        d.stop()

    def test_truncated_without_tcp(self):
        up = Upstream(tcp=False)
        d = Daemon("--upstream", up.addr)
        out = d.gai("bigudp.test", family=4)
        self.assertEqual(out.count(" 10."), 5, out)
        self.assertRegex(d.gai("big.test", family=4), rf"A:{NO_RECORD}")
        d.stop()

    def test_resolv_conf_that_comes_later(self):
        d = Daemon()
        c = subprocess.Popen([CLIENT, "gai", "0", "0", "h1.test"], stdout=subprocess.PIPE, text=True,
                             env={**os.environ, "DNSSD_UDS_PATH": d.path})
        time.sleep(0.3)
        Daemon.write(d.resolv, "nameserver 127.0.0.99\nsearch corp.test lan.test\n")
        up = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        try:
            up.bind(("127.0.0.99", 53))
        except PermissionError:
            c.kill()
            self.skipTest("port 53 needs root")
        helper = Upstream()
        asked = []
        up.settimeout(5)

        def relay(times):
            for _ in range(times):
                q, src = up.recvfrom(4096)
                end = q.index(b"\0", 12) + 1
                asked.append(q[12:end])
                r = q[:2] + b"\x81\x83" + q[4:] if b"corp" in q else helper.answer(q, False)[0][1]
                up.sendto(r, src)
        relay(2)
        out = c.communicate(timeout=10)[0]
        self.assertRegex(out, "10.0.0.1 .*fd00::1")
        self.assertLess(ms(out), 700)

        t = threading.Thread(target=relay, args=(4,))
        t.start()
        out = d.gai("h7")
        t.join()
        self.assertRegex(out, r"name=h7.lan.test. 10.0.0.7 .*name=h7.lan.test. fd00::1")
        self.assertEqual({bytes(a) for a in asked[2:]}, {wire("h7.corp.test"), wire("h7.lan.test")})
        up.close()
        d.stop()


class Protocol(Base):
    """Speaks the protocol directly, also in ways Apple's library doesn't."""

    def connect(self):
        s = socket.socket(socket.AF_UNIX)
        s.connect(self.d.path)
        s.settimeout(3)
        return s

    @staticmethod
    def message(op, body=b"", ctx=b"\1\2\3\4\5\6\7\x08", ipc_flags=0, version=1):
        return struct.pack(">IIII", version, len(body), ipc_flags, op) + ctx + struct.pack(">I", 0) + body

    @staticmethod
    def query(name, qtype=A, flags=0x11000):
        return struct.pack(">II", flags, 0) + name.encode() + b"\0" + struct.pack(">HH", qtype, 1)

    def read(self, s, n):
        data = b""
        while len(data) < n:
            part = s.recv(n - len(data))
            self.assertTrue(part, "closed")
            data += part
        return data

    def reply(self, s):
        h = self.read(s, 28)
        version, size, _, op = struct.unpack(">IIII", h[:16])
        self.assertEqual(version, 1)
        b = self.read(s, size)
        return op, h[16:24], *struct.unpack(">Iii", b[:12]), b[12:]

    def closed(self, s):
        try:
            return s.recv(100) == b""
        except ConnectionResetError:
            return True

    def test_byte_by_byte(self):
        s = self.connect()
        for b in self.message(8, self.query("h1.test")):
            s.send(bytes([b]))
        self.assertEqual(self.read(s, 4), bytes(4))
        op, ctx, flags, ifi, err, rest = self.reply(s)
        self.assertEqual((op, ctx, flags, ifi, err), (68, b"\1\2\3\4\5\6\7\x08", 2, 0, 0))
        self.assertEqual(rest, b"h1.test.\0" + struct.pack(">HHH", 1, 1, 4) + b"\x0a\0\0\1" + struct.pack(">I", 300))

    def shared(self):
        s = self.connect()
        s.send(self.message(1))
        self.assertEqual(self.read(s, 4), bytes(4))
        return s

    def test_error_code_ways(self):
        s = self.shared()
        a, b = socket.socketpair()
        m = self.message(8, b"\0" + self.query("h1.test"), b"AAAAaaaa")
        s.send(m[:-1])
        s.sendmsg([m[-1:]], [(socket.SOL_SOCKET, socket.SCM_RIGHTS, array.array("i", [b.fileno()]))])
        b.close()
        self.assertEqual(a.recv(10), bytes(4))
        self.assertEqual(a.recv(10), b"", "the daemon closes the error socket")
        self.assertEqual(self.reply(s)[:2], (68, b"AAAAaaaa"))

        path = self.d.dir + "/err"
        named = socket.socket(socket.AF_UNIX)
        named.bind(path)
        named.listen(1)
        named.settimeout(3)
        s.send(self.message(8, path.encode() + b"\0" + self.query("a..b"), b"BBBBbbbb"))
        c, _ = named.accept()
        self.assertEqual(struct.unpack(">i", c.recv(4))[0], BAD_PARAM)

        s.send(self.message(8, self.query("h2.test"), b"CCCCcccc", 4) + self.message(6, b"\0" * 20, b"DDDDdddd", 4))
        got = {r[1]: r for r in (self.reply(s), self.reply(s))}
        self.assertEqual(got[b"DDDDdddd"][0], 73)
        self.assertEqual(got[b"DDDDdddd"][4], UNSUPPORTED)
        self.assertEqual(got[b"CCCCcccc"][0], 68)
        s.send(self.message(8, b"\0" + self.query("h1.test")))
        self.assertTrue(self.closed(s), "an empty path without a socket")

    def test_bad_messages(self):
        for m in (self.message(8, self.query("h1.test"), version=2), self.message(99), self.message(0),
                  struct.pack(">II", 1, 1 << 30) + bytes(20)):
            s = self.connect()
            s.send(m)
            self.assertTrue(self.closed(s), m)
        for body in (b"", b"\0" * 8, b"\0" * 8 + b"noend", self.query("h1.test")[:-1], self.query("x" * 64), self.query("y" * 2000)):
            s = self.connect()
            s.send(self.message(8, body))
            self.assertEqual(struct.unpack(">i", self.read(s, 4))[0], BAD_PARAM, body)
        s = self.connect()
        s.send(self.message(8, self.query("dead.test")) + self.message(8, self.query("h1.test")))
        self.assertTrue(s.recv(4) in (bytes(4), b"") and self.closed(s), "one request per plain connection")

    def test_slow_reader_and_sudden_ends(self):
        before = self.d.fds()
        s = self.shared()
        s.send(b"".join(self.message(8, self.query("big.test", AAAA), struct.pack(">Q", i), 4) for i in range(200)))
        time.sleep(0.5)
        other = self.connect()
        other.send(self.message(8, self.query("h1.test")))
        self.assertEqual(self.read(other, 4), bytes(4))
        for _ in range(200 * 200):
            self.assertEqual(self.reply(s)[0], 68)
        for _ in range(300):
            c = self.shared()
            c.send(b"".join(self.message(8, self.query(f"slow-{random.random()}.test"), struct.pack(">Q", i), 4) for i in range(3)))
            c.close()
        s.close(), other.close()
        time.sleep(1.2)
        self.assertEqual(self.d.fds(), before)

    def test_fuzz(self):
        before = self.d.fds()
        rng = random.Random(5)
        for _ in range(int(os.environ.get("FUZZ", "3000"))):
            s = self.connect()
            s.setblocking(False)
            m = b"" if rng.random() < .4 else self.message(1)
            for _ in range(rng.randrange(1, 5)):
                op = rng.choice([1, 8, 8, 8, 15, 15, 13, 63, 19, 6, 5, 2])
                body = rng.choice([self.query(rng.choice(["h1.test", "", "slow.test", "\\", "."])), b"DaemonVersion\0",
                                   struct.pack(">III", 0, 0, rng.randrange(5)) + b"h2.test\0", b""])
                m += self.message(op, (b"\0" if rng.random() < .3 else b"") + body, ipc_flags=rng.choice([0, 4, 4, 1, 2]))
            m = bytearray(m)
            for _ in range(rng.choice([0, 0, 1, 3, 10])):
                m[rng.randrange(len(m))] = rng.randrange(256)
            fds = [os.dup(1) for _ in range(rng.choice([0, 0, 1, 3, 12]))]
            anc = [(socket.SOL_SOCKET, socket.SCM_RIGHTS, array.array("i", fds))] if fds else []
            try:
                s.sendmsg([bytes(m)], anc)
            except OSError:
                pass
            for f in fds:
                os.close(f)
            s.close()
        time.sleep(1.5)
        s = self.connect()
        s.send(self.message(8, self.query("h1.test")))
        self.assertEqual(self.read(s, 4), bytes(4))
        s.close()
        time.sleep(0.3)
        self.assertEqual(self.d.fds(), before)


class Messages(unittest.TestCase):
    def test_fuzz(self):
        r = subprocess.run([BIN, "fuzz", os.environ.get("FUZZ_MESSAGES", "1000000")], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue(all(int(n) > 1000 for n in re.findall(r"\d+", r.stdout)), r.stdout)


def build():
    san = ["-g", "-O1", "-Wall", "-Wextra", "-fsanitize=address,undefined", "-fno-sanitize-recover=all"]
    subprocess.check_call([CC, *san, "-o", BIN, *(f"{HERE}/{f}.c" for f in ("dns_test", "dns", "dns_msg"))])
    if os.path.exists(SRC + "/mDNSShared/dnssd_clientstub.c"):
        inc = [f"-I{SRC}/{d}" for d in ("mDNSCore", "mDNSShared", "mDNSShared/utilities", "mDNSPosix")]
        defs = ["-D_GNU_SOURCE", "-DHAVE_IPV6", "-DNOT_HAVE_SA_LEN", "-DUSES_NETLINK", "-DHAVE_LINUX", "-DTARGET_OS_LINUX"]
        subprocess.check_call([CC, "-g", "-O1", "-w", *defs, *inc, "-o", CLIENT, HERE + "/dns_testclient.c",
                               *(f"{SRC}/mDNSShared/{f}.c" for f in ("dnssd_clientstub", "dnssd_clientlib", "dnssd_ipc")), "-lpthread"])


if __name__ == "__main__":
    build()
    unittest.main(warnings="ignore")
