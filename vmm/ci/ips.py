#!/usr/bin/env python3
"""Print the useful part of a macOS .ips crash report: the reason, the
application-specific messages and the crashed thread's stack."""
import json, sys

for path in sys.argv[1:]:
    text = open(path, errors="replace").read()
    head, _, body = text.partition("\n")
    try:
        r = json.loads(body)
    except ValueError:
        print(text[:3000]); continue
    print("process:", r.get("procName"), "pid", r.get("pid"), "at", json.loads(head).get("timestamp"))
    print("exception:", json.dumps(r.get("exception")), "| termination:", json.dumps(r.get("termination")))
    for k, v in (r.get("asi") or {}).items():
        print("asi", k, ":", " | ".join(v) if isinstance(v, list) else v)
    for k in ("ktriageinfo", "vmSummary"):
        if r.get(k): print(k, ":", str(r[k])[:600])
    images = r.get("usedImages", [])
    for t in r.get("threads", []):
        if not t.get("triggered"): continue
        print("crashed thread:", t.get("name") or t.get("queue") or t.get("id"))
        for i, f in enumerate(t.get("frames", [])[:40]):
            img = images[f["imageIndex"]] if f.get("imageIndex", -1) < len(images) else {}
            print(f"  {i:2} {img.get('name', '?'):40} {f.get('symbol', hex(f.get('imageOffset', 0)))}+{f.get('symbolLocation', 0)}")
        st = t.get("threadState", {})
        print("  state:", {k: v.get("value") for k, v in st.items() if isinstance(v, dict) and k in ("rip", "rsp", "rax", "rdi", "rsi", "trap", "err", "cr2")})
