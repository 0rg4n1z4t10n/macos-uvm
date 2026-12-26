#!/usr/bin/env python3
"""Tests base-spec.sh on Linux or macOS: test_base_spec.py HOSTFS. Makes a disk from a small recovery-like tree
with hostfs and reads it back: launchd's job cache holds only our jobs, Apple's job files are in the .uvm-disabled folders.
Off macOS a stand-in for plutil converts with plistlib."""
import hashlib, json, os, plistlib, shutil, stat, subprocess, sys, tempfile, time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from test_hostfs import Volume  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
RECOVERY = os.path.join(HERE, "../recovery")
OURS = ["com.github.uvm.agent", "com.github.uvm.dns", "com.github.uvm.net"]
PLUTIL = """#!%s
import plistlib, sys
a = sys.argv[1:]
assert a[0] == "-convert" and a[2] == "-o", a
data = plistlib.load(open(a[4], "rb"))
fmt = plistlib.FMT_XML if a[1] == "xml1" else plistlib.FMT_BINARY
out = sys.stdout.buffer if a[3] == "-" else open(a[3], "wb")
plistlib.dump(data, out, fmt=fmt, sort_keys=False)
"""


def job(label, **more):
    return dict(more, Label=label, ProgramArguments=["/usr/libexec/" + label.split(".")[-1]], RunAtLoad=True)


def write(path, data, mode=0o644):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(data)
    os.chmod(path, mode)


def recovery(root, daemons):
    lib = root + "/System/Library"
    for label in ("com.apple.trustd", "com.apple.configd"):
        write("%s/LaunchDaemons/%s.plist" % (lib, label), plistlib.dumps(job(label)))
    write(lib + "/LaunchAgents/com.apple.Installer.plist", plistlib.dumps(job("com.apple.Installer")))
    cache = {"LaunchDaemons": daemons,
             "LaunchAgents": {"/System/Library/LaunchAgents/com.apple.Installer.plist": job("com.apple.Installer")},
             "AppExtensions": {"com.apple.point": {"/System/Library/A.appex": {"Plist": job("com.apple.A"), "Order": [1, 2], "Label": {"text": "deep"}}},
                               "com.apple.list": [job("com.apple.B"), "a string"]},
             "SystemLibraryTreeState": job("com.apple.state"), "Text": "two\nlines of text", "Data": bytes(range(200)),
             "Paths": ["/System/Library/LaunchDaemons"], "Version": 3}
    write(lib + "/xpc/launchd.plist", plistlib.dumps(cache, fmt=plistlib.FMT_BINARY))
    write(lib + "/CoreServices/SystemVersion.plist", plistlib.dumps({"ProductBuildVersion": "0TEST"}))
    write(lib + "/Templates/Data/private/etc/hosts", b"127.0.0.1 localhost\n")
    write(lib + "/Templates/Data/private/etc/passwd", b"# a comment\nroot:*:0:0:System Administrator:/var/root:/bin/sh\n_trustd:*:282:282:trustd:/var/empty:/usr/bin/false\n")
    os.makedirs(lib + "/Templates/Data/Library/Keychains")
    os.makedirs(lib + "/Templates/Data/private/var/root/deeper")
    os.chmod(lib + "/Templates/Data/private/var/root", 0)
    write(lib + "/Filesystems/apfs.fs/Contents/Resources/apfs_boot_util", b"apple", 0o755)
    write(lib + "/Filesystems/virtiofs.fs/Contents/Resources/mount_virtiofs", b"apple", 0o755)
    write(lib + "/dyld/notes", b"no cache here")
    write(root + "/usr/bin/true", b"true", 0o755)
    write(root + "/usr/libexec/cc_fips_test", b"apple", 0o755)
    write(root + "/sbin/launchd", b"apple's launchd", 0o755)


def files(disk):
    return {path: (mode, data) for path, mode, data in Volume(disk).tree()}


def check_recorded(work):
    """What "system" is a hash of: the spec's lines up to that one, for a system that has every folder and file they may name."""
    root = work + "/every"
    write(root + "/usr/share/firmlinks", b"/usr/local\tusr/local\n/System/Library/Caches\tSystem/Library/Caches\n/Users\tUsers\n")
    folders = ["/bin", "/sbin", "/usr/bin", "/usr/sbin", "/usr/lib", "/usr/libexec"]
    folders += ["/usr/share/" + d for d in "zoneinfo zoneinfo.default misc terminfo locale icu file vim".split()]
    folders += ["/System/Library/" + d for d in "OpenSSL Perl Security Sandbox Templates/Data xpc LaunchDaemons OpenDirectory DirectoryServices Extensions/System.kext Filesystems/apfs.fs Filesystems/hfs.fs dyld".split()]
    folders += ["/System/Volumes/Preboot/Cryptexes/" + d for d in ("OS/System/Library/dyld", "App")]
    for d in folders:
        os.makedirs(root + d, exist_ok=True)
    for f in ("SystemVersion.plist", "systemversion.plist", "SystemVersion.bundle/English.lproj/SystemVersion.strings"):
        write(root + "/System/Library/CoreServices/" + f, b"")
    env = dict(os.environ, ROOT=root, GUEST=work + "/none", WORK=work + "/every-work", WARM=work + "/none", KEEP=".")
    for what, want in RECORDED.items():
        out = subprocess.run([HERE + "/base-spec.sh", what], env=env, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL).stdout.decode()
        lines = out[:out.index("\nsystem\n")].replace(root, "ROOT").splitlines()
        lines = [l for l in lines if l.split("\t")[0] not in ("volume", "room")]
        got = hashlib.sha256("\n".join(lines).encode()).hexdigest()[:16]
        assert got == want, "%s takes other files of macOS's (%s): images that a released uvm built from: host:%s would be refused\n%s" % (what, got, what, "\n".join(lines))


def write_spec(work, what, env):
    """With less room than a base has, as the disk is read here as a whole."""
    spec = subprocess.check_output([HERE + "/base-spec.sh", what], env=env)
    assert spec.count(b"room\t6144\n") == 1
    write(work + "/spec", spec.replace(b"room\t6144\n", b"room\t8\n"))


def check(hostfs, work, daemons, what, true=True):
    root, guest, out = work + "/root", work + "/guest", work + "/work"
    shutil.rmtree(work, ignore_errors=True)
    recovery(root, daemons)
    if not true:  # as in macOS 11.0.1's recovery
        os.remove(root + "/usr/bin/true")
    write(guest + "/uvm-pid1", b"ours", 0o755)
    env = dict(os.environ, ROOT=root, GUEST=guest, WORK=out, WARM=work + "/none")
    if sys.platform != "darwin":
        write(work + "/bin/plutil", (PLUTIL % sys.executable).encode(), 0o755)
        env["PATH"] = work + "/bin:" + env["PATH"]
    write_spec(work, what, env)
    said = [json.loads(subprocess.check_output([hostfs, kind, work + "/spec", work + "/disk." + kind])) for kind in ("image", "map")]
    assert said[0] == said[1], said
    listed = subprocess.check_output([hostfs, "list", work + "/disk.map"], text=True)
    assert root + "/sbin/launchd\n" in listed and guest not in listed and out not in listed and RECOVERY not in listed, listed
    shutil.rmtree(out)
    time.sleep(0.01)
    write_spec(work, what, env)
    assert json.loads(subprocess.check_output([hostfs, "map", work + "/spec", work + "/disk.again"])) == said[0], "another disk from the same files"
    shutil.rmtree(out)
    subprocess.check_call([hostfs, "copy", work + "/disk.map", work + "/disk.copy"])
    disk = open(work + "/disk.image", "rb").read()
    assert disk == open(work + "/disk.copy", "rb").read()
    got = files(disk)
    os.chmod(root + "/System/Library/Templates/Data/private/var/root", 0o700)
    lib = "/System/Library"
    listed = lambda d: sorted(p[len(d) + 1:] for p in got if p.startswith(d + "/") and "/" not in p[len(d) + 1:])
    assert listed(lib + "/LaunchDaemons") == [label + ".plist" for label in OURS], listed(lib + "/LaunchDaemons")
    assert listed(lib + "/LaunchDaemons.uvm-disabled") == ["com.apple.configd.plist", "com.apple.trustd.plist"]
    assert listed(lib + "/LaunchAgents") == [] and stat.S_ISDIR(got[lib + "/LaunchAgents"][0])
    assert listed(lib + "/LaunchAgents.uvm-disabled") == ["com.apple.Installer.plist"]
    for label in OURS:
        mode, data = got["%s/LaunchDaemons/%s.plist" % (lib, label)]
        assert mode == stat.S_IFREG | 0o644 and data == open("%s/%s.plist" % (RECOVERY, label), "rb").read(), label
    name = "/LaunchDaemons.uvm-disabled/com.apple.trustd.plist"
    assert got[lib + name][1] == open(root + lib + name.replace(".uvm-disabled", ""), "rb").read()
    cache = plistlib.loads(got[lib + "/xpc/launchd.plist"][1])
    assert cache["Paths"] == ["/System/Library/LaunchDaemons"] and cache["Version"] == 3, cache
    assert cache["LaunchAgents"] == {}, cache["LaunchAgents"]
    assert cache["AppExtensions"] == {"com.apple.point": {"/System/Library/A.appex": {"Order": [1, 2], "Label": {"text": "deep"}}}, "com.apple.list": ["a string"]}, cache["AppExtensions"]
    assert "SystemLibraryTreeState" not in cache and cache["Text"] == "two\nlines of text" and cache["Data"] == bytes(range(200)), cache
    wanted = {"%s/LaunchDaemons/%s.plist" % (lib, label): plistlib.load(open("%s/%s.plist" % (RECOVERY, label), "rb")) for label in OURS}
    kept = {k: v for k, v in daemons.items() if not isinstance(v, dict)}
    assert cache["LaunchDaemons"] == dict(kept, **wanted), cache["LaunchDaemons"]
    assert (got.get(lib + "/BaseSystem", (0, None))[1] == b"/private/var/run/uvm-as-recovery") == (what != "recovery")
    users = got.get(lib + "/Templates/Data/private/etc/master.passwd")
    assert users == (None if what == "recovery" else (stat.S_IFREG | 0o600, b"root:*:0:0::0:0:System Administrator:/var/root:/bin/sh\n_trustd:*:282:282::0:0:trustd:/var/empty:/usr/bin/false\n")), users
    folders = got["/usr/local/uvm/folders"][1].split(b"\0")
    assert b"./Library/Keychains" in folders and b"./private/var/root" in folders and not [f for f in folders if f.startswith(b"./private/etc")], folders
    assert (b"./private/var/protected/trustd/private" in folders) == (what != "recovery"), folders
    assert got[lib + "/Filesystems/virtiofs.fs/Contents/Resources/mount_virtiofs"] == (stat.S_IFREG | 0o755, b"apple")
    for f in (lib + "/Filesystems/apfs.fs/Contents/Resources/apfs_boot_util", "/usr/libexec/cc_fips_test"):
        assert got[f] == (stat.S_IFREG | 0o755, b"true" if true else b"#!/bin/sh\nexit 0\n"), f
    assert got["/usr/libexec/rc.temporaryDataVolume.sh"][1] == open(RECOVERY + "/datavolume.sh", "rb").read()
    assert got["/usr/libexec/rc.temporaryDataVolume"] == got["/usr/libexec/rc.temporaryDataVolume.sh"]
    assert got["/sbin/launchd.apple"][1] == b"apple's launchd" and got["/sbin/launchd"][1] == b"ours"
    return len(got)


RECORDED = {"full": "8175697221cf357e", "small": "fef38770e85c0abd"}


def main(hostfs):
    work = tempfile.mkdtemp()
    try:
        check_recorded(work)
        apple = {"/System/Library/LaunchDaemons/com.apple.%s.plist" % n: job("com.apple." + n, KeepAlive={"Label": "not this"})
                 for n in ("trustd", "configd")}
        apple["/System/Library/LaunchDaemons/notes"] = {"no label": True}
        apple["/System/Library/LaunchDaemons/text"] = "kept"
        found = {}
        for what in ("full", "small", "recovery"):
            found[what] = check(hostfs, work + "/a", apple, what)
            check(hostfs, work + "/b", {}, what, true=False)
    finally:
        shutil.rmtree(work)
    print("base-spec.sh: %s files, folders and links; none of Apple's jobs in launchd's cache or LaunchDaemons" %
          ", ".join("%s %d" % (what, n) for what, n in found.items()))


if __name__ == "__main__":
    main(os.path.abspath(sys.argv[1]))
