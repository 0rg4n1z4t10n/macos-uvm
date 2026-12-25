#!/usr/bin/env python3
"""Tests of net.c's DHCP client, BPF parsing and options against a simulated server (Linux)."""
import os, re, socket, struct, subprocess, sys, tempfile, threading, time, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
TMP = tempfile.mkdtemp(prefix="test_net")
BIN = os.path.join(TMP, "net_test")
MAC, SMAC = bytes.fromhex("020102030405"), bytes.fromhex("0a0b0c0d0e0f")
SERVER, CLIENT = "192.168.65.1", "192.168.65.7"


def ip(a): return socket.inet_aton(a)
def opt(code, data): return bytes([code, len(data)]) + data


def csum(data):
    data += b"\0" * (len(data) % 2)
    s = sum(struct.unpack(f">{len(data) // 2}H", data))
    while s >> 16:
        s = (s & 0xffff) + (s >> 16)
    return ~s & 0xffff


def parse_request(f):
    assert f[6:12] == MAC and f[12:14] == b"\x08\x00", f.hex()
    iph, udp, b = f[14:34], f[34:42], f[42:]
    assert csum(iph) == 0
    ulen = struct.unpack(">H", udp[4:6])[0]
    assert struct.unpack(">H", iph[2:4])[0] == 20 + ulen == len(f) - 14
    assert csum(iph[12:20] + b"\0\x11" + udp[4:6] + f[34:]) == 0
    assert udp[:4] == struct.pack(">HH", 68, 67)
    assert len(b) >= 300 and b[0:3] == b"\1\1\6" and b[28:34] == MAC and b[236:240] == b"\x63\x82\x53\x63"
    opts, p = {}, 240
    while b[p] != 255:
        opts[b[p]] = b[p + 2:p + 2 + b[p + 1]]
        p += 2 + b[p + 1]
    return dict(dst=f[:6], src_ip=iph[12:16], dst_ip=iph[16:20], xid=b[4:8], ciaddr=b[12:16],
                type=opts[53][0], opts=opts)


def reply(xid, kind, options=b"", yiaddr=CLIENT, dst=MAC, mac=MAC, udp_sum=0xbeef, trailer=b""):
    b = b"\2\1\6\0" + xid + bytes(8) + ip(yiaddr) + bytes(8) + mac + bytes(10 + 64 + 128)
    b += b"\x63\x82\x53\x63" + opt(53, bytes([kind])) + options + b"\xff"
    udp = struct.pack(">HHHH", 67, 68, 8 + len(b), udp_sum) + b
    iph = bytearray(struct.pack(">BBHHHBBH4s4s", 0x45, 0, 20 + len(udp), 1, 0, 64, 17, 0, ip(SERVER), ip(yiaddr)))
    iph[10:12] = struct.pack(">H", csum(bytes(iph)))
    return dst + SMAC + b"\x08\x00" + bytes(iph) + udp + trailer


VMNET = (opt(54, ip(SERVER)) + opt(1, ip("255.255.255.0")) + opt(3, ip(SERVER)) + opt(6, ip(SERVER)) +
         opt(51, struct.pack(">I", 86400)))


class Server:
    def __init__(self, handler):
        self.sock, self.child = socket.socketpair(socket.AF_UNIX, socket.SOCK_DGRAM)
        self.seen, self.handler = [], handler
        self.thread = threading.Thread(target=self.loop, daemon=True)
        self.thread.start()

    def loop(self):
        while True:
            try:
                f = self.sock.recv(4096)
            except OSError:
                return
            if not f:
                return
            r = parse_request(f)
            self.seen.append((time.monotonic(), r))
            for out in self.handler(r, len(self.seen)) or []:
                self.sock.send(out)

    def run(self, mode=0, ms=3000, extra=()):
        out = subprocess.run([BIN, "dhcp", str(self.child.fileno()), MAC.hex(), str(mode), str(ms), *extra],
                             pass_fds=[self.child.fileno()], capture_output=True, text=True, timeout=30)
        self.sock.close()
        assert out.returncode == 0, out.stderr
        return out.stdout, [r for _, r in self.seen], [t for t, _ in self.seen]


def normal(r, n):
    return [reply(r["xid"], 2 if r["type"] == 1 else 5, VMNET)]


class Dhcp(unittest.TestCase):
    def test_acquire(self):
        out, seen, _ = Server(normal).run()
        self.assertRegex(out, r"^result=1 .* addr=192\.168\.65\.7/24 router=192\.168\.65\.1 server=192\.168\.65\.1 "
                              r"dns=192\.168\.65\.1 lease=86400,43200,75600 search=\[\]")
        self.assertEqual([r["type"] for r in seen], [1, 3])
        self.assertEqual(seen[1]["opts"][50], ip(CLIENT))
        self.assertEqual(seen[1]["opts"][54], ip(SERVER))
        self.assertEqual(seen[0]["xid"], seen[1]["xid"])
        self.assertTrue(all(r["dst"] == b"\xff" * 6 and r["src_ip"] == bytes(4) for r in seen))
        self.assertLess(float(re.search(r"ms=([\d.]+)", out)[1]), 50)

    def test_lost_packets_are_resent_fast(self):
        out, seen, at = Server(lambda r, n: normal(r, n) if n in (3, 5) else None).run()
        self.assertIn("result=1", out)
        self.assertEqual([r["type"] for r in seen], [1, 1, 1, 3, 3])
        self.assertAlmostEqual(at[1] - at[0], 0.05, delta=0.03)
        self.assertAlmostEqual(at[2] - at[1], 0.10, delta=0.03)
        self.assertAlmostEqual(at[4] - at[3], 0.05, delta=0.03)

    def test_nak_starts_over(self):
        def h(r, n):
            return [reply(r["xid"], 6, opt(54, ip(SERVER)), "0.0.0.0")] if n == 2 else normal(r, n)
        out, seen, _ = Server(h).run()
        self.assertIn("result=1", out)
        self.assertEqual([r["type"] for r in seen], [1, 3, 1, 3])
        self.assertNotEqual(seen[1]["xid"], seen[2]["xid"])

    def test_request_never_answered(self):
        out, seen, _ = Server(lambda r, n: normal(r, n) if r["type"] == 1 or n > 7 else None).run(ms=6000)
        self.assertIn("result=1", out)
        self.assertEqual([r["type"] for r in seen], [1, 3, 3, 3, 3, 3, 1, 3])

    def test_foreign_and_broken_replies_are_ignored(self):
        def h(r, n):
            good = normal(r, n)[0]
            other = bytes.fromhex("0a0000000001")
            return [b"", b"\1", good[:60], reply(b"nope", 2, VMNET), reply(r["xid"], 2, VMNET, mac=other),
                    reply(r["xid"], 2, VMNET, dst=other), reply(r["xid"], 2, VMNET, "0.0.0.0"),
                    good[:14] + b"\x65" + good[15:], good[:20] + b"\x20\x01" + good[22:],
                    good[:50] + b"\1" * 8 + good[58:], reply(r["xid"], 99, VMNET), good][1 if n else 0:]
        out, seen, _ = Server(h).run()
        self.assertIn("result=1", out)
        self.assertEqual(len(seen), 2)

    def test_broadcast_reply_padding_and_odd_options(self):
        o = (b"\0\0" + opt(54, ip(SERVER)) + opt(6, ip("1.1.1.1") + ip("8.8.8.8") + b"\1") +
             opt(15, b"lan.example\0") + opt(51, struct.pack(">I", 100)) + opt(58, struct.pack(">I", 1000)))
        out, _, _ = Server(lambda r, n: [reply(r["xid"], 2 if r["type"] == 1 else 5, o, dst=b"\xff" * 6,
                                               trailer=b"\0" * 9)]).run()
        self.assertRegex(out, r"addr=192.168.65.7/24 router=0.0.0.0 .*dns=1.1.1.1 dns=8.8.8.8 lease=100,50,88 "
                              r"search=\[lan.example\]")

    def test_search_list(self):
        for data, want in ((b"\3eng\7example\3com\0\4corp\xc0\4", "eng.example.com corp.example.com"),
                           (b"\3eng\7example\3com\0\4corp\xc0\x40", "eng.example.com"),
                           (b"\3a b\0", ""), (b"\xc0\0", ""), (b"\5ab", ""), (b"\1a\0\1b\0", "a b")):
            o = VMNET + opt(15, b"ignored.example") + opt(119, data)
            out, _, _ = Server(lambda r, n: [reply(r["xid"], 2 if r["type"] == 1 else 5, o)]).run()
            self.assertIn(f"search=[{want or 'ignored.example'}]", out, data)

    def test_no_server(self):
        out, seen, _ = Server(lambda r, n: None).run(ms=400)
        self.assertRegex(out, r"^result=0 ms=4\d\d")
        self.assertEqual(len(seen), 4)

    def test_renew_and_rebind(self):
        extra = (CLIENT, SERVER, SMAC.hex())
        out, seen, _ = Server(normal).run(1, extra=extra)
        self.assertIn("result=1", out)
        r = seen[0]
        self.assertEqual((r["type"], r["dst"], r["src_ip"], r["dst_ip"], r["ciaddr"]),
                         (3, SMAC, ip(CLIENT), ip(SERVER), ip(CLIENT)))
        self.assertFalse({50, 54} & set(r["opts"]))
        out, seen, _ = Server(normal).run(2, extra=extra)
        r = seen[0]
        self.assertEqual((r["dst"], r["src_ip"], r["dst_ip"]), (b"\xff" * 6, ip(CLIENT), b"\xff" * 4))
        out, _, _ = Server(lambda r, n: [reply(r["xid"], 6, b"", "0.0.0.0")]).run(1, extra=extra)
        self.assertIn("result=-1", out)


class Parts(unittest.TestCase):
    def tool(self, *a):
        r = subprocess.run([BIN, *a], capture_output=True, text=True, timeout=300)
        self.assertEqual(r.returncode, 0, r.stderr)
        return r.stdout

    def test_bpf_buffer(self):
        buf = b""
        for f in (b"a" * 41, b"b" * 60, b"c" * 3):
            h = struct.pack("=IIIIH", 1, 2, len(f), len(f), 18) + f
            buf += h + b"\0" * (-len(h) % 4)
        self.assertEqual(self.tool("bpf", buf.hex()).split(), ["61" * 41, "62" * 60, "63" * 3])
        self.assertEqual(self.tool("bpf", buf[:70].hex()).split(), ["61" * 41])
        self.assertEqual(self.tool("bpf", (b"\0" * 40).hex()), "")

    def test_filter(self):
        good = reply(b"abcd", 2, VMNET)
        for frame, want in ((good, "pass"), (good[:37] + b"\x43" + good[38:], "drop"),
                            (good[:12] + b"\x86\xdd" + good[14:], "drop"), (good[:23] + b"\6" + good[24:], "drop"),
                            (good[:20] + b"\0\1" + good[22:], "drop"), (good[:20], "drop"),
                            (good[:14] + b"\x46" + good[15:34] + b"\0" * 4 + good[34:], "pass")):
            self.assertEqual(self.tool("filter", frame.hex()).strip(), want, frame[:40].hex())

    def test_lease(self):
        path = TMP + "/lease"; self.assertEqual(self.tool("lease", path, "10.1.2.3/20,10.1.0.1,9.9.9.9,8.8.8.8"), "")
        self.assertEqual(open(path).read(), "interface en7\naddress 10.1.2.3\nmask 255.255.240.0\nrouter 10.1.0.1\ndns 9.9.9.9\ndns 8.8.8.8\n")

    def test_resolv_conf(self):
        want = "nameserver 9.9.9.9\nsearch a.example b\n"
        for kind in ("link", "file", "none", "dangling"):
            d = tempfile.mkdtemp(dir=TMP)
            os.makedirs(d + "/run"), os.makedirs(d + "/etc")
            run, etc = d + "/run/resolv.conf", d + "/etc/resolv.conf"
            if kind in ("link", "dangling"):
                os.symlink("../run/resolv.conf" if kind == "link" else "../gone/x", etc)
            if kind == "file":
                open(etc, "w").write("old")
            self.assertEqual(self.tool("resolv", run, etc, "9.9.9.9", "a.example b"), "")
            self.assertEqual((open(run).read(), open(etc).read()), (want, want), kind)
            self.assertEqual(os.path.islink(etc), kind == "link")
            self.assertEqual(sorted(os.listdir(d + "/run") + os.listdir(d + "/etc")), ["resolv.conf"] * 2)
        self.assertIn("No such file", self.tool("resolv", TMP + "/x/r", TMP + "/y/r", "9.9.9.9", ""))

    def test_options(self):
        self.assertIn("if=en0 timeout=30000 static=0", self.tool("options", "en0"))
        self.assertRegex(self.tool("options", "en0", "--static", "10.0.0.2/8,10.0.0.1,1.1.1.1,8.8.4.4", "--timeout", "5"),
                         r"timeout=5 static=1 addr=10.0.0.2/8 router=10.0.0.1 .*dns=1.1.1.1 dns=8.8.4.4")
        self.assertRegex(self.tool("options", "--dns", "9.9.9.9", "en0", "--static", "10.0.0.2/32,10.0.0.1,1.1.1.1"),
                         r"/32 .*server=0.0.0.0 dns=9.9.9.9 lease")
        for bad in ([], ["en0", "x"], ["en0", "--dns"], ["en0", "--dns", "x"], ["en0", "--timeout", "0"],
                    ["en0", "--static", "1.2.3.4,1.1.1.1"], ["en0", "--static", "1.2.3.4/33,1.1.1.1"],
                    ["en0", "--static", "1.2.3.4/24"], ["en0"] + ["--dns", "1.1.1.1"] * 5, ["en0", "--what", "1"]):
            self.assertEqual(self.tool("options", *bad), "bad\n", bad)

    def test_fuzz(self):
        out = self.tool("fuzz", os.environ.get("FUZZ", "200000"))
        self.assertGreater(int(re.search(r", (\d+) leases", out)[1]), 100, out)


if __name__ == "__main__":
    subprocess.check_call([os.environ.get("CC", "gcc"), "-g", "-O1", "-Wall", "-Wextra",
                           "-fsanitize=address,undefined", "-fno-sanitize-recover=all", "-o", BIN,
                           HERE + "/net_test.c", HERE + "/net_dhcp.c"])
    unittest.main(warnings="ignore")
