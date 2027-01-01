import base64, json, plistlib, secrets, subprocess, sys, collections, re
from concurrent.futures import ThreadPoolExecutor
def curl(*a, data=None):
    r = subprocess.run(["curl", "-sS", "-m", "90", "--compressed", "-w", "\n%{http_code}", *a], input=data, capture_output=True)
    body, _, code = r.stdout.rpartition(b"\n")
    return int(code or 0), body, r.stderr.decode()[:200].strip()
CA = ["--cacert", "apple-root.pem"]
def show(x, d=0, most=5):
    p = "  " * d
    if isinstance(x, dict):
        for k in list(x)[:60]:
            v = x[k]
            if isinstance(v, (dict, list)): print(p + str(k), type(v).__name__, len(v)); (d < most) and show(v, d + 1, most)
            else: print(p + str(k) + ":", str(v)[:160])
    elif isinstance(x, list):
        for v in x[:2]:
            if isinstance(v, (dict, list)): show(v, d + 1, most); print(p + "  --")
            else: print(p + "- " + str(v)[:160])
print("### gdmf pmv without and with Apple's root")
print(curl("https://gdmf.apple.com/v2/pmv")[::2])
c, b, e = curl(*CA, "https://gdmf.apple.com/v2/pmv"); print(c, len(b), e)
try:
    pmv = json.loads(b); show(pmv, most=3)
    for s in pmv:
        for os, l in pmv[s].items():
            print(s, os, [(x.get("ProductVersion"), x.get("Build"), len(x.get("SupportedDevices", []))) for x in l][:60])
    boards = {d for s in pmv.values() for l in s.values() for x in l for d in x.get("SupportedDevices", [])}
    print("mac boards", sorted(b for b in boards if b.startswith("Mac-")))
    print("others", sorted(b for b in boards if not b.startswith("Mac-")))
except Exception as x: print("bad", x, b[:300])
print("### mesu")
for u in ["macos/com_apple_macOSIPSW/com_apple_macOSIPSW.xml", "bridgeos/com_apple_bridgeOSIPSW/com_apple_bridgeOSIPSW.xml", "visionos/com_apple_visionOSIPSW/com_apple_visionOSIPSW.xml", "com_apple_macOSIPSW/com_apple_macOSIPSW.xml",
          "macos/com_apple_MobileAsset_MacSoftwareUpdate/com_apple_MobileAsset_MacSoftwareUpdate.xml", "com_apple_MobileAsset_SoftwareUpdate/com_apple_MobileAsset_SoftwareUpdate.xml", "tvos/com_apple_tvOSIPSW/com_apple_tvOSIPSW.xml",
          "ios/com_apple_iOSIPSW/com_apple_iOSIPSW.xml", "com_apple_iOSIPSW/com_apple_iOSIPSW.xml", "macos/com_apple_MobileAsset_MacRecoveryOSUpdate/com_apple_MobileAsset_MacRecoveryOSUpdate.xml"]:
    c, b, e = curl("https://mesu.apple.com/assets/" + u); print("==", u, c, len(b), e)
    if c == 200:
        try: show(plistlib.loads(b), 1, 9 if "IPSW" in u else 3)
        except Exception as x: print("bad", x, b[:200])
print("### itunes version")
for u in ["https://s.mzstatic.com/version", "http://itunes.apple.com/WebObjects/MZStore.woa/wa/com.apple.jingle.appserver.client.MZITunesClientCheck/version", "https://itunes.apple.com/WebObjects/MZStore.woa/wa/com.apple.jingle.appserver.client.MZITunesClientCheck/version"]:
    c, b, e = curl("-L", u); print("==", u, c, len(b), e)
    if c == 200:
        try:
            p = plistlib.loads(b); print(list(p)); m = p["MobileDeviceSoftwareVersionsByVersion"]; print(list(m))
            top = m[max(m, key=int)]; print(list(top)); dev = top["MobileDeviceSoftwareVersions"]; print(len(dev), sorted(dev)[:400]); k = sorted(dev)[-1]; show(dev[k], 1, 6)
            urls = {x for x in re.findall(rb"https?://[^<]+?\.ipsw", b)}; print("ipsw urls", len(urls), sorted(urls)[:3], collections.Counter(u.split(b"/")[2] for u in urls))
        except Exception as x: print("bad", repr(x), b[:200])
print("### pallas")
def pallas(kind, audience, **more):
    c, b, e = curl(*CA, "-H", "Content-Type: application/json", "--data-binary", "@-", "https://gdmf.apple.com/v2/assets",
                   data=json.dumps({"ClientVersion": 2, "CertIssuanceDay": "2024-12-05", "AssetType": kind, "AssetAudience": audience, **more}).encode())
    if c != 200: return c, b[:200], e
    parts = b.split(b"."); d = json.loads(base64.urlsafe_b64decode(parts[1] + b"=="))
    return c, d, json.loads(base64.urlsafe_b64decode(parts[0] + b"=="))
MAC, IOS = "60b55e25-a8ed-4f45-826c-c1495a4ccc65", "01c1d682-6e8f-4908-b724-5501fe3f5e5c"
first = True
for kind in ["com.apple.MobileAsset.MacSoftwareUpdate", "com.apple.MobileAsset.MacRecoveryOSUpdate", "com.apple.MobileAsset.RecoveryOSUpdate", "com.apple.MobileAsset.SFRSoftwareUpdate", "com.apple.MobileAsset.macOSIPSW", "com.apple.macOSIPSW", "com.apple.MobileAsset.MacIPSW", "com.apple.bridgeOSIPSW"]:
    for who in [{}, {"HWModelStr": "J274AP", "ProductType": "Macmini9,1"}, {"HWModelStr": "VMA2MACOSAP", "ProductType": "VirtualMac2,1"}, {"HWModelStr": "Mac-CFF7D910A743CAAF", "ProductType": "iMac20,1"}]:
        c, d, h = pallas(kind, MAC, ProductVersion="0", BuildVersion="0", Build="0", CompatibilityVersion=20, **who)
        if c != 200: print(kind, who, c, d, h); continue
        a = d.get("Assets", [])
        print(kind, who, c, len(a), [(x.get("OSVersion"), x.get("Build"), x.get("PrerequisiteBuild"), x.get("__RelativePath", "")[-12:], x.get("_DownloadSize")) for x in a][:30])
        if a and first: first = False; print({k: (str(v)[:80]) for k, v in h.items()}); show({k: v for k, v in d.items() if k != "Assets"}); show(a[0], 1, 3)
for v in ["26.6.2", "15.6.1", "14.6.1", "13.6", "12.6.1", "11.7.10", "27.0", "27.3.1"]:
    c, d, h = pallas("com.apple.MobileAsset.MacSoftwareUpdate", MAC, ProductVersion="0", BuildVersion="0", Build="0", CompatibilityVersion=20, HWModelStr="J274AP", ProductType="Macmini9,1", RequestedProductVersion=v, Supervised=True, DelayRequested=False)
    print("asked", v, c, [(x.get("OSVersion"), x.get("Build"), x.get("_DownloadSize")) for x in d.get("Assets", [])] if c == 200 else d)
for kind in ["com.apple.MobileAsset.SoftwareUpdate"]:
    c, d, h = pallas(kind, IOS, ProductVersion="0", BuildVersion="0", Build="0", CompatibilityVersion=20, HWModelStr="D93AP", ProductType="iPhone17,1")
    print(kind, c, [(x.get("OSVersion"), x.get("Build"), x.get("__BaseURL", "") + x.get("__RelativePath", ""), x.get("_DownloadSize")) for x in d.get("Assets", [])] if c == 200 else d)
print("### third parties")
for u in ["https://api.ipsw.me/v4/devices", "https://api.ipsw.me/v4/device/VirtualMac2,1?type=ipsw", "https://api.ipsw.me/v4/device/iPhone17,1?type=ipsw", "https://api.ipsw.me/v4/ipsw/26.6.2", "https://api.appledb.dev/ios/macOS/index.json", "https://api.appledb.dev/ios/macOS;25G83.json", "https://api.appledb.dev/ios/macOS/main.json", "https://api.appledb.dev/main.json"]:
    c, b, e = curl("-L", u); print("==", u, c, len(b), e)
    try: j = json.loads(b); show(j, 1, 4)
    except Exception as x: print(b[:100])
print("### osrecovery, diagnostics")
def osr(path, board, mlb="0" * 17, os="default"):
    A = ["-A", "InternetRecovery/1.0"]
    c, b, e = curl(*A, "-D", "-", "-o", "/dev/null", "http://osrecovery.apple.com/")
    m = re.search(rb"(?i)set-cookie: (session=[^;]*)", b)
    body = "cid=%s\nsn=%s\nbid=%s\nk=%s\nfg=%s" % (secrets.token_hex(8).upper(), mlb, board, secrets.token_hex(32).upper(), secrets.token_hex(32).upper()) + ("\nos=" + os if os else "")
    c, b, e = curl(*A, "-b", m[1].decode(), "-H", "Content-Type: text/plain", "--data-binary", "@-", "http://osrecovery.apple.com/InstallationPayload/" + path, data=body.encode())
    return c, dict(l.split(": ", 1) for l in b.decode("latin1").splitlines() if ": " in l), b[:120]
boards = open("tools/apple-index/boards.txt").read().split()
def one(a):
    try: return a, osr(*a)
    except Exception as x: return a, (0, {}, repr(x))
with ThreadPoolExecutor(6) as p:
    for a, (c, d, b) in p.map(one, [("Diagnostics", x, "0" * 17, o) for x in boards[:6] + boards[-6:] for o in (None, "default")]):
        print(a[0], a[1], a[3], c, {k: v for k, v in d.items() if k in ("AP", "AU", "CU", "AH")} or b)
