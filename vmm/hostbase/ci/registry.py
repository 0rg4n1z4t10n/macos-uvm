#!/usr/bin/env python3
"""A container registry in a folder, for tests on this machine only: registry.py PORT FOLDER. Push and pull as in the OCI distribution
specification, no deleting, no access control; it listens on 127.0.0.1."""
import hashlib, http.server, os, re, sys, urllib.parse, uuid

ROOT = sys.argv[2]


class Registry(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def answer(self, status, body=b"", **headers):
        self.send_response(status)
        for k, v in {"Content-Length": len(body), **{k.replace("_", "-"): v for k, v in headers.items()}}.items():
            self.send_header(k, str(v))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def file(self, kind, name):
        path = os.path.join(ROOT, kind, re.sub(r"[^\w.-]", "_", name))
        os.makedirs(os.path.dirname(path), exist_ok=True)
        return path

    def save(self, path, mode="wb"):
        left = int(self.headers.get("Content-Length", 0))
        with open(path, mode) as f:
            while left and (data := self.rfile.read(min(left, 1 << 20))):
                f.write(data)
                left -= len(data)

    def handle_all(self):
        url = urllib.parse.urlsplit(self.path)
        query = dict(urllib.parse.parse_qsl(url.query))
        m = re.fullmatch(r"/v2/(.+)/(blobs/uploads|blobs|manifests)/?([^/]*)", url.path)
        if url.path == "/v2/":
            return self.answer(200, b"{}")
        if not m:
            return self.answer(404)
        name, kind, what = m.groups()
        if kind == "blobs/uploads":
            part = self.file("parts", what or uuid.uuid4().hex)
            if self.command == "POST" and "digest" not in query:
                open(part, "wb").close()
                return self.answer(202, Location="/v2/%s/blobs/uploads/%s" % (name, os.path.basename(part)), Range="0-0")
            self.save(part, "ab")
            if "digest" not in query:
                return self.answer(202, Location=url.path, Range="0-%d" % max(0, os.path.getsize(part) - 1))
            h = hashlib.sha256()
            with open(part, "rb") as f:
                while data := f.read(1 << 20):
                    h.update(data)
            if "sha256:" + h.hexdigest() != query["digest"]:
                return self.answer(400, b'{"errors":[{"code":"DIGEST_INVALID"}]}')
            os.replace(part, self.file("blobs", query["digest"]))
            return self.answer(201, Location="/v2/%s/blobs/%s" % (name, query["digest"]))
        if kind == "manifests" and self.command == "PUT":
            path = self.file("manifests", name + "@" + what)
            self.save(path)
            digest = "sha256:" + hashlib.sha256(open(path, "rb").read()).hexdigest()
            for to in (path, self.file("manifests", name + "@" + digest)):
                open(to + ".type", "w").write(self.headers.get("Content-Type", ""))
                to != path and open(to, "wb").write(open(path, "rb").read())
            return self.answer(201, Docker_Content_Digest=digest)
        path = self.file(kind, what if kind == "blobs" else name + "@" + what)
        if self.command not in ("GET", "HEAD") or not os.path.exists(path):
            return self.answer(404, b'{"errors":[{"code":"NOT_FOUND"}]}')
        body = open(path, "rb").read()
        kept = path + ".type"
        self.answer(200, body, Docker_Content_Digest="sha256:" + hashlib.sha256(body).hexdigest(),
                    Content_Type=open(kept).read() if os.path.exists(kept) else "application/octet-stream")

    do_GET = do_HEAD = do_POST = do_PATCH = do_PUT = handle_all


http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Registry).serve_forever()
