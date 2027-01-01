#!/usr/bin/env python3
"""look.py: what is in Apple's Diagnostics images, by names, sizes, kinds and single lines. Keeps nothing."""
import importlib.util, pathlib, subprocess, sys
spec = importlib.util.spec_from_file_location("index", pathlib.Path(__file__).parents[1] / "apple-index/apple-index.py")
index = importlib.util.module_from_spec(spec); spec.loader.exec_module(index)
run = lambda *a: subprocess.run(a, capture_output=True, text=True, errors="replace").stdout
work = pathlib.Path("/tmp/diag"); work.mkdir()
told = index.service("Diagnostics", "Mac-CFF7D910A743CAAF")
C = "https://swcdn.apple.com/content/downloads/"
images = [("service", {"address": told["AU"], "pieces": told["CU"], "told": told})]
images += [(n, {"address": C + p + "/AppleDiagnostics.dmg", "pieces": C + p + "/AppleDiagnostics.chunklist"}) for n, p in [("catalog-001-68446", "26/37/001-68446/r1dbqtmf3mtpikjnd04cq31p4jk91dceh8"), ("catalog-041-91758", "06/50/041-91758-A_M8T44LH2AW/b5r4og05fhbgatve4agwy4kgkzv07mdid9")]]
for name, e in images:
    print("=====", name, e["address"]); i = index.fetch(e, work); print(e["sha256"], e["bytes"]); print(run("file", str(i)))
    d = work / name; print(run("7z", "x", "-y", "-o" + str(d), str(i))[-900:])
    for inner in [p for p in d.rglob("*") if p.is_file() and p.suffix in (".hfs", ".apfs", ".img")]:
        print(run("7z", "x", "-y", "-o" + str(inner) + ".d", str(inner))[-400:])
    files = [p for p in d.rglob("*") if p.is_file() and not p.is_symlink()]
    print(len(files), "files", sum(p.stat().st_size for p in files))
    print(run("bash", "-c", "cd '%s'; find . -maxdepth 7 | head -250" % d))
    for p in sorted(files, key=lambda p: -p.stat().st_size)[:60]: print(p.stat().st_size, p.relative_to(d), run("file", "-b", str(p))[:110].strip())
    for p in files:
        if p.name in ("SystemVersion.plist", "com.apple.Boot.plist", "PlatformSupport.plist") or p.suffix == ".plist" and p.stat().st_size < 3000 and "diagnos" in str(p).lower(): print("--", p.relative_to(d)); print(run("bash", "-c", "plistutil -i '%s' 2>/dev/null || cat '%s'" % (p, p))[:2500])
    for p in files:
        if "EFI" in run("file", "-b", str(p)) or p.suffix == ".efi": print("-- lines", p.relative_to(d)); print(run("bash", "-c", "(strings -n 8 '%s'; strings -el -n 6 '%s') | grep -iE 'error|unsupported|board|SMC|fail|http|server|boot|kernel|model|serial|panic|protocol|load|\\.efi|version|copyright' | sort -u | cut -c1-140 | head -160" % (p, p)))
