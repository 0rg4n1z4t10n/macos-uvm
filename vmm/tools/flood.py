#!/usr/bin/env python3
"""flood.py PORT: gives /N (N MB of data that doesn't repeat within 1 MB) to every GET; answers a PUT with the SHA-256 of what came. Prints the SHA-256 of 100 MB."""
import hashlib, os, sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

BLOCK = os.urandom(1 << 20)


class Server(ThreadingHTTPServer):
    request_queue_size = 128


class Flood(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_GET(self):
        n = int(self.path[1:])
        self.send_response(200)
        self.send_header("Content-Length", str(n << 20))
        self.end_headers()
        for _ in range(n):
            self.wfile.write(BLOCK)

    def do_PUT(self):
        left, digest = int(self.headers["Content-Length"]), hashlib.sha256()
        while left:
            data = self.rfile.read(min(left, 1 << 20))
            if not data:
                return
            digest.update(data)
            left -= len(data)
        answer = digest.hexdigest().encode() + b"\n"
        self.send_response(200)
        self.send_header("Content-Length", str(len(answer)))
        self.end_headers()
        self.wfile.write(answer)

    def log_message(self, *_):
        pass


if __name__ == "__main__":
    print(hashlib.sha256(BLOCK * 100).hexdigest(), flush=True)
    server = Server(("", int(sys.argv[1])), Flood)
    server.daemon_threads = True
    server.serve_forever()
