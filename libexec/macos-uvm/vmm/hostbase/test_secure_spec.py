#!/usr/bin/env python3
"""Tests base-spec.sh recovery with KEEP, as mkbase.sh's SECURE=1 runs it, on Linux or macOS: test_secure_spec.py HOSTFS.
Makes a disk from a small recovery-like tree with hostfs and reads it back: launchd's job cache and job folders hold the jobs
whose label matches mkbase.sh's KEEP and ours, the rest of Apple's job files are in the .uvm-disabled folders, as
recovery/launchd-edit.py --keep leaves an APFS disk. Without KEEP launchd starts none of Apple's jobs: all their files are in the
.uvm-disabled folders and its cache holds only ours. Off macOS a stand-in
for plutil converts with plistlib."""
import os, plistlib, re, shutil, stat, subprocess, sys, tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from test_hostfs import Volume  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
RECOVERY = os.path.join(HERE, "../recovery")
OURS = ["com.github.uvm.agent", "com.github.uvm.dns", "com.github.uvm.net"]
LIB = "/System/Library"
PLUTIL = """#!%s
import plistlib, sys
a = sys.argv[1:]
assert a[0] == "-convert" and a[2] == "-o", a
data = plistlib.load(open(a[4], "rb"))
fmt = plistlib.FMT_XML if a[1] == "xml1" else plistlib.FMT_BINARY
out = sys.stdout.buffer if a[3] == "-" else open(a[3], "wb")
plistlib.dump(data, out, fmt=fmt, sort_keys=False)
"""


def keep_list():
    text = open(os.path.join(HERE, "../ci/mkbase.sh")).read()
    return re.search(r"SECURE:-}\" = 1 \] && KEEP='([^']+)'", text).group(1)


def job(label, **more):
    return dict(more, Label=label, ProgramArguments=["/usr/libexec/" + label.split(".")[-1]], RunAtLoad=True)


def write(path, data, mode=0o644):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(data)
    os.chmod(path, mode)


DAEMONS = {"com.apple.trustd": job("com.apple.trustd"), "com.apple.configd": job("com.apple.configd"),
           "com.apple.amfid": job("com.apple.MobileFileIntegrity", KeepAlive={"Label": "com.apple.configd"}),
           "nolabel": {"Program": "/usr/libexec/x"}}
AGENTS = {"com.apple.cfprefsd.agent": job("com.apple.cfprefsd.xpc.agent"), "com.apple.Installer": job("com.apple.Installer")}


def recovery(root):
    for d, jobs in (("LaunchDaemons", DAEMONS), ("LaunchAgents", AGENTS)):
        for name, j in jobs.items():
            write("%s%s/%s/%s.plist" % (root, LIB, d, name), plistlib.dumps(j))
    write(root + LIB + "/LaunchDaemons/broken.plist", b"not a plist")
    cache = {"LaunchDaemons": {"%s/LaunchDaemons/%s.plist" % (LIB, n): j for n, j in DAEMONS.items()},
             "LaunchAgents": {"%s/LaunchAgents/%s.plist" % (LIB, n): j for n, j in AGENTS.items()},
             "Paths": [LIB + "/LaunchDaemons"], "Version": 3}
    cache["LaunchDaemons"][LIB + "/LaunchDaemons/text"] = "kept"
    write(root + LIB + "/xpc/launchd.plist", plistlib.dumps(cache, fmt=plistlib.FMT_BINARY))
    write(root + LIB + "/CoreServices/SystemVersion.plist", plistlib.dumps({"ProductBuildVersion": "0TEST"}))
    write(root + LIB + "/Templates/Data/private/etc/hosts", b"127.0.0.1 localhost\n")
    os.makedirs(root + LIB + "/Templates/Data/Library/Keychains")
    write(root + LIB + "/Filesystems/apfs.fs/Contents/Resources/apfs_boot_util", b"apple", 0o755)
    write(root + LIB + "/dyld/notes", b"no cache here")
    write(root + "/usr/bin/true", b"true", 0o755)
    write(root + "/usr/libexec/cc_fips_test", b"apple", 0o755)
    write(root + "/sbin/launchd", b"apple's launchd", 0o755)
    return cache


def make(hostfs, work, keep):
    root, guest = work + "/root", work + "/guest"
    shutil.rmtree(work, ignore_errors=True)
    cache = recovery(root)
    write(guest + "/uvm-pid1", b"ours", 0o755)
    env = dict(os.environ, ROOT=root, GUEST=guest, WORK=work + "/work", WARM=work + "/none")
    env.pop("KEEP", None)
    if keep is not None:
        env["KEEP"] = keep
    if sys.platform != "darwin":
        write(work + "/bin/plutil", (PLUTIL % sys.executable).encode(), 0o755)
        env["PATH"] = work + "/bin:" + env["PATH"]
    spec = subprocess.check_output([HERE + "/base-spec.sh", "recovery"], env=env)
    write(work + "/spec", spec.replace(b"room\t6144\n", b"room\t8\n"))
    subprocess.check_call([hostfs, "image", work + "/spec", work + "/disk.img"], stdout=subprocess.DEVNULL)
    got = {path: (mode, data) for path, mode, data in Volume(open(work + "/disk.img", "rb").read()).tree()}
    return root, cache, got


def listed(got, d):
    return sorted(p[len(d) + 1:] for p in got if p.startswith(d + "/") and "/" not in p[len(d) + 1:])


def ours():
    return {"%s/LaunchDaemons/%s.plist" % (LIB, label): plistlib.load(open("%s/%s.plist" % (RECOVERY, label), "rb")) for label in OURS}


def check_secure(hostfs, work):
    root, cache, got = make(hostfs, work, keep_list())
    assert listed(got, LIB + "/LaunchDaemons") == sorted(["broken.plist", "com.apple.amfid.plist", "com.apple.trustd.plist"]
                                                          + [label + ".plist" for label in OURS]), listed(got, LIB + "/LaunchDaemons")
    assert listed(got, LIB + "/LaunchDaemons.uvm-disabled") == ["com.apple.configd.plist", "nolabel.plist"]
    assert listed(got, LIB + "/LaunchAgents") == ["com.apple.cfprefsd.agent.plist"]
    assert listed(got, LIB + "/LaunchAgents.uvm-disabled") == ["com.apple.Installer.plist"]
    for label in OURS:
        mode, data = got["%s/LaunchDaemons/%s.plist" % (LIB, label)]
        assert mode == stat.S_IFREG | 0o644 and data == open("%s/%s.plist" % (RECOVERY, label), "rb").read(), label
    name = "/LaunchDaemons/com.apple.trustd.plist"
    assert got[LIB + name][1] == open(root + LIB + name, "rb").read()
    jobs = plistlib.loads(got[LIB + "/xpc/launchd.plist"][1])
    assert jobs["Paths"] == cache["Paths"] and jobs["Version"] == 3, jobs
    daemons = {k: v for k, v in cache["LaunchDaemons"].items() if not k.endswith("configd.plist") and not k.endswith("nolabel.plist")}
    assert jobs["LaunchDaemons"] == dict(daemons, **ours()), jobs["LaunchDaemons"]
    assert list(jobs["LaunchAgents"]) == [LIB + "/LaunchAgents/com.apple.cfprefsd.agent.plist"], jobs["LaunchAgents"]
    folders = got["/usr/local/uvm/folders"][1].split(b"\0")
    assert b"./Library/Keychains" in folders and not [f for f in folders if f.startswith(b"./private/etc")], folders
    for f in (LIB + "/Filesystems/apfs.fs/Contents/Resources/apfs_boot_util", "/usr/libexec/cc_fips_test"):
        assert got[f] == (stat.S_IFREG | 0o755, b"true"), f
    assert got["/usr/libexec/rc.temporaryDataVolume.sh"][1] == open(RECOVERY + "/datavolume.sh", "rb").read()
    assert got[LIB + "/Templates/Data/private/etc/rc.cdrom.sh"] == (stat.S_IFREG | 0o555, open(RECOVERY + "/rc.cdrom.sh", "rb").read())
    assert got["/sbin/launchd.apple"][1] == b"apple's launchd" and got["/sbin/launchd"][1] == b"ours"
    return len(got)


def check_only_ours(hostfs, work):
    _, cache, got = make(hostfs, work, "^none of apple's$")
    assert listed(got, LIB + "/LaunchDaemons") == ["broken.plist"] + [label + ".plist" for label in OURS], listed(got, LIB + "/LaunchDaemons")
    jobs = plistlib.loads(got[LIB + "/xpc/launchd.plist"][1])
    assert jobs["LaunchDaemons"] == dict({LIB + "/LaunchDaemons/text": "kept"}, **ours()) and jobs["LaunchAgents"] == {}, jobs


def check_default(hostfs, work):
    root, cache, got = make(hostfs, work, None)
    apple = sorted(n + ".plist" for n in list(DAEMONS) + ["broken"])
    assert listed(got, LIB + "/LaunchDaemons") == [label + ".plist" for label in OURS], listed(got, LIB + "/LaunchDaemons")
    assert listed(got, LIB + "/LaunchDaemons.uvm-disabled") == apple, listed(got, LIB + "/LaunchDaemons.uvm-disabled")
    assert listed(got, LIB + "/LaunchAgents") == [] and listed(got, LIB + "/LaunchAgents.uvm-disabled") == sorted(n + ".plist" for n in AGENTS)
    name = "/LaunchDaemons.uvm-disabled/com.apple.trustd.plist"
    assert got[LIB + name][1] == open(root + LIB + name.replace(".uvm-disabled", ""), "rb").read()
    jobs = plistlib.loads(got[LIB + "/xpc/launchd.plist"][1])
    assert jobs["Paths"] == cache["Paths"] and jobs["Version"] == 3, jobs
    assert jobs["LaunchDaemons"] == dict({LIB + "/LaunchDaemons/text": "kept"}, **ours()) and jobs["LaunchAgents"] == {}, jobs
    assert got["/sbin/launchd.apple"][1] == b"apple's launchd" and got["/sbin/launchd"][1] == b"ours"
    assert b"./Library/Keychains" in got["/usr/local/uvm/folders"][1].split(b"\0")


def main(hostfs):
    work = tempfile.mkdtemp()
    try:
        n = check_secure(hostfs, work + "/a")
        check_only_ours(hostfs, work + "/b")
        check_default(hostfs, work + "/c")
    finally:
        shutil.rmtree(work)
    print("base-spec.sh recovery with mkbase.sh's KEEP: %d files, folders and links; launchd keeps the services the checks need, ours added; without KEEP only ours" % n)


if __name__ == "__main__":
    main(os.path.abspath(sys.argv[1]))
