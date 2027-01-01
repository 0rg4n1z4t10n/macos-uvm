import json, urllib.request, time, importlib.util, collections
s = importlib.util.spec_from_file_location("index", "tools/apple-index/apple-index.py"); i = importlib.util.module_from_spec(s); s.loader.exec_module(i)
def get(p): time.sleep(1); return json.loads(i.get("https://api.applesn.info/v1/" + p))
print(json.dumps(get("status"))[:5000]); print(json.dumps(get("os/families"))[:3000])
rows, n = [], 1
while True:
    r = get("os?osStr=macOS&limit=500&beta=false&page=%d" % n); rows += r["items"]
    if n >= r["pages"]: break
    n += 1
print(len(rows), "macOS entries"); print(json.dumps(next(r for r in rows if r["build"] == "25G83"))[:1800])
theirs = collections.defaultdict(set)
for r in rows:
    for x in r["sources"]:
        for l in x["links"]:
            if not x["prerequisiteBuilds"]: theirs[x["type"]].add(i.secure(l["url"]))
db = collections.defaultdict(set)
for r in json.loads(i.get(i.APPLEDB, timeout=300))["ios"]:
    if r["osStr"] in ("macOS", "OS X", "Mac OS X"):
        for x in r.get("sources") or []:
            for l in x.get("links", []):
                if not x.get("prerequisiteBuild"): db[x["type"]].add(i.secure(l["url"]))
for k in sorted(theirs | db): print(k, "AppleSN", len(theirs[k]), "AppleDB", len(db[k]), "only AppleSN", len(theirs[k] - db[k]), sorted(theirs[k] - db[k])[:6], "only AppleDB", len(db[k] - theirs[k]))
