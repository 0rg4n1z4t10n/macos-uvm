#!/usr/bin/env python3
"""server.py FILE: a web server for main.swift, on a port of its own that it writes into FILE."""
import http.server
import pathlib
import sys
import time


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_):
        pass

    def say(self, status, body=b"", **headers):
        self.send_response(status)
        for name, value in headers.items():
            self.send_header(name.replace("_", "-"), value)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def do_GET(self):
        got = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        path = self.path.split("?")[0]
        if path == "/moved":
            self.say(307, Location="/echo?moved")
        elif path == "/refused":
            self.say(302, b"stay", Location="/no")
        elif path == "/gone":
            self.say(404, b"no such thing")
        elif path == "/big":
            self.say(200, b"x" * 5000000)
        elif path == "/stop":
            self.say(200, b"y" * 5000000, X_Stop="1")
        elif path == "/slow":
            time.sleep(7)
            self.say(200, b"late")
        else:
            self.say(200, ("%s %s %d %s %s" % (self.command, self.path, len(got), self.headers.get("Authorization"), self.headers.get("Accept"))).encode(), X_Said="hi")

    do_PUT = do_POST = do_HEAD = do_GET


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
pathlib.Path(sys.argv[1]).write_text(str(server.server_port))
server.serve_forever()
