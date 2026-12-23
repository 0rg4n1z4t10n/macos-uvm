import json, sys, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
runners = {}; nid = [100]; lock = threading.Lock()
class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def send(self, code, obj=None):
        b = json.dumps(obj).encode() if obj is not None else b""
        self.send_response(code); self.send_header("Content-Type","application/json"); self.send_header("Content-Length",str(len(b))); self.end_headers(); self.wfile.write(b)
    def do_GET(self):
        p = self.path.split("?")[0]
        with lock:
            if p == "/orgs/acme/actions/runner-groups": return self.send(200, {"total_count":1,"runner_groups":[{"id":1,"name":"Default"}]})
            if p == "/orgs/acme/actions/runners": return self.send(200, {"total_count":len(runners),"runners":list(runners.values())})
            if p.startswith("/orgs/acme/actions/runners/"):
                rid = int(p.rsplit("/",1)[1]); r = runners.get(rid)
                return self.send(200, r) if r else self.send(404, {"message":"Not Found"})
        self.send(404, {"message":"nope"})
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if self.headers.get("Authorization") != "Bearer test-token": return self.send(401, {"message":"Bad credentials"})
        with lock:
            nid[0]+=1; r = {"id":nid[0],"name":body["name"],"status":"offline","busy":False,"labels":[{"name":l} for l in body["labels"]]}
            runners[r["id"]] = r
        self.send(201, {"runner":r, "encoded_jit_config":"JIT-"+body["name"]})
    def do_PATCH(self):  # test hook: simulate the guest runner
        rid = int(self.path.rsplit("/",1)[1]); body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        with lock:
            if body.get("gone"): runners.pop(rid, None)
            elif rid in runners: runners[rid].update(body)
        self.send(200, {})
    def do_DELETE(self):
        rid = int(self.path.rsplit("/",1)[1])
        with lock: existed = runners.pop(rid, None)
        self.send(204) if existed else self.send(404, {"message":"Not Found"})
ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
