#!/usr/bin/env python3
"""test.py AGENT_BINARY | HOST:PORT: check the C agent, here or in a guest, against the protocol."""
import json, socket, struct, subprocess, sys, time

addr, srv = ("127.0.0.1", 17070), None
if ":" in sys.argv[1]:
    host, port = sys.argv[1].rsplit(":", 1)
    addr = host, int(port)
else:
    srv = subprocess.Popen([sys.argv[1], "--port", str(addr[1])], stderr=subprocess.DEVNULL)


def call(req, stdin=None, after=()):
    s = socket.create_connection(addr, 10)
    f = lambda t, b=b"": s.sendall(struct.pack(">BI", t, len(b)) + b)
    f(1, json.dumps(req).encode())
    if stdin is not None:
        f(2, stdin)
        f(3)
    for t, b in after:
        time.sleep(0.3)
        f(t, b)
    r, frames = s.makefile("rb"), []
    while True:
        h = r.read(5)
        if len(h) < 5:
            return frames
        t, n = struct.unpack(">BI", h)
        frames.append((t, r.read(n)))


def run(argv, stdin=b"", after=(), **kw):
    fr = call(dict({"op": "exec", "argv": argv, "env": {}, "tty": False, "rows": 24, "cols": 80}, **kw), stdin, after)
    st = [json.loads(b)["status"] for t, b in fr if t == 6]
    return b"".join(b for t, b in fr if t == 4), b"".join(b for t, b in fr if t == 5), st[0] if st else None, fr


try:
    for _ in range(90 if srv is None else 50):
        try:
            socket.create_connection(addr, 1).close()
            break
        except OSError:
            time.sleep(0.1 if srv else 1)
    if srv is None:
        print(run(["sh", "-c", "sw_vers; uname -a; id; uptime"])[0].decode())
    fr = call({"op": "ping"})
    assert fr[0][0] == 10 and json.loads(fr[0][1])["version"] == 1, fr
    assert run(["echo", "hi / \"é\" 😀\n"])[:3] == ("hi / \"é\" 😀\n\n".encode(), b"", 0)
    assert run(["sh", "-c", "echo out; echo err >&2; exit 7"])[:3] == (b"out\n", b"err\n", 7)
    assert run(["cat"], b"x" * 300000)[0] == b"x" * 300000
    assert run(["sh", "-c", "echo $A; pwd"], env={"A": "b c"}, cwd="/tmp")[0] in (b"b c\n/tmp\n", b"b c\n/private/tmp\n")
    out = run(["no-such-command"])
    assert out[2] == 127 and out[3][0][0] == 8, out
    assert run(["sleep", "30"], None, [(9, b'{"signal":15}')])[2] == 143
    assert run(["sh", "-c", "kill -9 $$"])[2] == 137
    out = run(["sh", "-c", "tty >/dev/null && stty size"], None, tty=True, rows=33, cols=101)
    assert out[0].strip() == b"33 101" and out[2] == 0, out
    t = time.time()
    assert run(["sh", "-c", "sleep 60 & echo done"])[0] == b"done\n" and time.time() - t < 10
    assert call({"op": "exec", "argv": ["true"], "user": "nobody-here"})[0][0] == 8
    print("agent: all checks passed")
finally:
    if srv:
        srv.kill()
