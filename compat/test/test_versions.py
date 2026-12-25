#!/usr/bin/env python3
"""Tests versions.py without a Mac: a stand-in for the VMM and the guest's agent that behaves or misbehaves by build."""
import json, os, subprocess, sys, tempfile, textwrap

here = os.path.dirname(os.path.abspath(__file__))
d = tempfile.mkdtemp()
ci = os.path.join(d, "vmm", "ci")
os.makedirs(ci)


def write(path, text):
    with open(path, "w") as f:
        f.write(textwrap.dedent(text).lstrip())
    os.chmod(path, 0o755)


write(os.path.join(d, "sudo"), '#!/bin/sh\nexec "$@"\n')
write(os.path.join(d, "fake-uvm-vmm-core"), "#!/bin/sh\nwhile sleep 0.1; do :; done\n")
write(os.path.join(ci, "direct-boot.sh"), """
    #!/bin/bash
    if [ "$1" = --stop ]; then pkill -f fake-uvm-vmm-core; exit 0; fi
    [ "$NET" = 1 ] || exit 9
    [ "$BUILD" = nostart ] && { echo "no such kernel"; exit 1; }
    nohup "%s" > /dev/null 2>&1 &
    [ "$BUILD" = silent ] || { [ "$BUILD" = picky ] && [ -n "${UVM_VMM_LINKEDIT-0}" ]; } || touch "$2/up"
    echo "$BUILD" > "$2/build"
    """ % os.path.join(d, "fake-uvm-vmm-core"))
write(os.path.join(ci, "uvmctl.py"), """
    #!/usr/bin/env python3
    import os, shutil, subprocess, sys, time
    d, cmd, rest = sys.argv[2], sys.argv[3], sys.argv[4:]
    if cmd == "wait-ready":
        open(d + "/vsock/00000002.00001b9f", "w").close()
        end = time.time() + float(rest[rest.index("--timeout") + 1])
        while not os.path.exists(d + "/up"):
            if time.time() > end:
                sys.exit(124)
            time.sleep(0.05)
        print('{"t": 1.5}')
        sys.exit()
    build = open(d + "/build").read().strip()
    if cmd == "put":
        shutil.copy(rest[-2], d + "/file")
    elif cmd == "get":
        shutil.copy(d + "/file", rest[-1])
        if build == "badfile":
            open(rest[-1], "ab").write(b"x")
    else:
        text = rest[-1]
        if "SystemVersion" in text:
            print("<string>%s</string>\\n24.6.0" % ("other" if build == "wrong" else build))
        elif "layer" in text:
            print("from the layer" if build != "nolayer" else "not found")
        elif "lookup" in text:
            print("started" + ("" if build == "noname" else "\\nlookup (3 ms)\\nconnected\\nanswer HTTP/1.1 200"))
        elif "curl" in text:
            print("Success" if build != "noweb" else "sorry")
        elif "kill -TERM 1" in text and build != "nohalt":
            subprocess.run(["pkill", "-f", "fake-uvm-vmm-core"])
    """)
builds = ["good", "wrong", "badfile", "noweb", "noname", "nohalt", "nolayer", "picky", "silent", "nostart"]
plan, out = os.path.join(d, "plan.json"), os.path.join(d, "out")
with open(plan, "w") as f:
    json.dump([{"version": "0", "build": b, "source": {"kind": "none"}, "env": {"BUILD": b}, "limit": 1, "halt": 2} for b in builds], f)


def base():
    for b in builds:
        p = os.path.join(out, "work", b, "base")
        os.makedirs(p, exist_ok=True)
        open(os.path.join(p, "boot-uuid"), "w").close()
        open(os.path.join(p, "layer.cdr"), "w").close()


def go(*args):
    base()
    r = subprocess.run([sys.executable, os.path.join(here, "versions.py"), "--vmm", d, "--out", out, "--plan", plan, *args],
                       env=dict(os.environ, PATH=d + ":" + os.environ["PATH"], BOOTS="2"), stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True)
    return r.returncode, r.stdout


def result(b):
    with open(os.path.join(out, "results", b + ".json")) as f:
        return json.load(f)


code, text = go("good")
assert code == 0 and "good     passed with default, first command after" in text, text
assert result("good")["passed"] and set(result("good")["boots"][0]["times"]) == {"ready", "command", "layer", "name", "web", "shutdown"}
code, text = go()
print(text)
assert code == 1 and "from an earlier run" in text
for b, step in dict(wrong="command", badfile="files", noweb="web", nohalt="shutdown", nolayer="layer", silent="boot", nostart="boot").items():
    checks = result(b)["boots"][0]["checks"]
    assert [k for k, c in checks.items() if not c["ok"]] == [step], (b, checks)
assert not result("noname")["boots"][0]["checks"]["name"]["ok"] and not result("noname")["passed"]
assert result("picky")["passed"] and result("picky")["runs_without"] == ["linkedit"] and result("picky")["settings"] != "default", result("picky")
assert len(result("good")["boots"]) == 2 and "comes up without: linkedit" in text
first = result("noweb")["when"]
code, text = go("noweb")
assert result("noweb")["when"] == first and "earlier run" in text
code, text = go("--again", "good", "wrong")
assert "wrong    FAILED" in text and text.count("earlier run") == 1, text
assert subprocess.run(["pgrep", "-f", "fake-uvm-vmm-core"], stdout=subprocess.DEVNULL).returncode == 1
code, text = go("nosuch")
assert code != 0 and "not in the plan" in text
print("all checks passed")
