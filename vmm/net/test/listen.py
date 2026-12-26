import socket, sys, threading
port, out = int(sys.argv[1]), sys.argv[2]
def tcp():
    s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(("0.0.0.0", port)); s.listen(50)
    while True:
        c, a = s.accept(); open(out, "a").write("tcp %s\n" % c.getsockname()[0]); c.close()
def udp():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.bind(("0.0.0.0", port))
    while True:
        d, a = s.recvfrom(100); open(out, "a").write("udp %s\n" % d.decode(errors="replace"))
threading.Thread(target=tcp, daemon=True).start(); udp()
