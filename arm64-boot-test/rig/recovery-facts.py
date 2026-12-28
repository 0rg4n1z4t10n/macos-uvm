#!/usr/bin/env python3
"""recovery-facts.py VERSION: what recovery's own start program may do to the system, read from Apple's image: the launchd jobs and scripts that start it, and the names in it that have to do with
power, modes and arguments. It runs nothing of Apple's and keeps nothing. Needs compat/arm64 of the versions branch as the folder it runs in."""
import json, os, plistlib, re, subprocess, sys, tempfile
sys.path.insert(0, os.getcwd())
from apfs import Disk, Volume
from catalogue import Apfs, sealed_disk, thin
from image import Image

v = sys.argv[1]
updates = {x["version"]: x["update"] for x in json.load(open("../recoveries.json"))["recoveries"] if x.get("update")}
e = next((e for e in json.load(open("images.json")) if e["version"] == v), None)
if v in updates:
    d = tempfile.mkdtemp(); lst = os.path.join(d, "l.json"); json.dump([x for x in [e] if x] + [{"version": v, "build": "", "url": updates[v]}], open(lst, "w"))
    subprocess.run([sys.executable, "recovery.py", lst, v, os.path.join(d, "r.dmg")], check=True, stdout=subprocess.DEVNULL)
    b = open(os.path.join(d, "r.dmg"), "rb").read(); s = Apfs(Volume(Disk(lambda at, n: b[at:at + n], 0, len(b))))
else:
    im = Image(e["url"]); ids = plistlib.loads(im.file("BuildManifest.plist"))["BuildIdentities"]
    s = Apfs(Volume(sealed_disk(im, im.under + next(i["Manifest"]["BaseSystem"]["Info"]["Path"] for i in ids if i["Info"]["DeviceClass"].lower() == "vma2macosap" and "BaseSystem" in i["Manifest"]))))

print("==", v, "CDIS:", *s.list("System/Installation/CDIS"))
ABOUT = re.compile(rb"CDIS|Springboard|recoveryos|launchprogress|OSInstaller|Install", re.I)
for f in ("System/Library/LaunchDaemons", "System/Library/LaunchAgents"):
    for n in s.list(f):
        raw = s.read(f + "/" + n)
        try: j = plistlib.loads(raw)
        except Exception: continue
        text = json.dumps(j, default=str).encode()
        if ABOUT.search(text): print("job", n, json.dumps({k: j[k] for k in ("Program", "ProgramArguments", "RunAtLoad", "KeepAlive", "LaunchEvents", "EnvironmentVariables", "LimitLoadToSessionType") if k in j}, default=str)[:400])
WORDS = re.compile(r"shut ?down|reboot|restart|halt|power ?off|nvram|boot-?mode|boot-?args|arguments|--\w|/usr/|/sbin/|\.app$|CDIS|exit|terminate|paired|activation|environment|OSINSTALL|no (users|volumes|system)", re.I)
for p in ("System/Installation/CDIS/Recovery Springboard.app/Contents/MacOS/Recovery Springboard", "usr/libexec/recoveryosd", "System/Installation/CDIS/launchprogresswindow", "usr/libexec/launchrecovery"):
    b = thin(s.read(p))
    print("--", p, len(b))
    seen = []
    for m in re.finditer(rb"[\x20-\x7e]{4,160}(?=\0)", b):
        t = m.group().decode()
        if WORDS.search(t) and t not in seen: seen.append(t)
    print("\n".join("   " + t for t in seen[:220]))
