#!/usr/bin/env python3
"""The parts of tools/checklayers.sh:
check.py manifests MANIFEST_SWIFT UVM_YAML...   parse recipes by the rules of uvm's BuildManifest.parse
check.py standin WORK XCODE_FOLDER              make small trees in place of a Mac's files, and stand-ins for its commands
check.py disks WORK XCODE_FOLDER VMM            read the disks that mklayer.sh made from them"""
import hashlib, os, plistlib, random, re, runpy, shlex, struct, sys

RUNTIME = "/Library/Developer/CoreSimulator/Volumes/iOS_22F77"
RUNTIMES = "/Library/Developer/CoreSimulator/Profiles/Runtimes"


def manifests(swift, *paths):
    import yaml
    source = open(swift).read()
    known = set(re.findall(r'"(\w+)"', re.search(r"let known: Set<String> = \[(.*?)\]", source, re.S).group(1)))
    kinds = ("run", "script", "copy", "reboot", "disable", "offline")
    assert all('map["%s"]' % k in source for k in kinds), "uvm's kinds of steps have changed"
    for path in paths:
        def need(ok, why):
            if not ok:
                sys.exit("%s: %s" % (path, why))
        m = yaml.safe_load(open(path))
        need(isinstance(m, dict), "not a mapping")
        need(set(m) <= known, "unknown keys %s" % (set(m) - known))
        need(re.fullmatch(r"recovery(:[^@]*)?(@sha256:[0-9a-fA-F]{64})?", str(m.get("from", ""))), "from: is not recovery")
        need(re.fullmatch(r"[1-9]\d*", str(m.get("cpus", 1))), "cpus")
        need(re.fullmatch(r"\d+([KMGT](i?B)?)?", str(m.get("memory", "4GiB"))), "memory")
        need(isinstance(m.get("provision", []), list), "provision is not a list")
        for i, step in enumerate(m.get("provision", [])):
            need(isinstance(step, dict) and len(set(step) & set(kinds)) == 1, "provision[%d]: not one kind of step" % i)
            need(set(step) <= set(kinds) | {"env", "args", "user"}, "provision[%d]: unknown keys" % i)
            need(isinstance(step.get("env", {}), dict), "provision[%d].env is not a mapping" % i)
            for kind in ("offline", "script"):
                script = step.get(kind, "")
                if script and "\n" not in script and re.search(r"^\.\.?/|^/|\.sh$", script):
                    need(os.access(os.path.join(os.path.dirname(path), script), os.X_OK), "no program %s" % script)
        print("%s: parses" % os.path.relpath(path))


def cache(seed, pages=64):
    """As much of a dyld cache as hostfs.c looks at (after vmm/hostbase/test_hostfs.py)."""
    at = pages * 4096
    data = bytearray(b"dyld_v1 x86_64h\0".ljust(at, b"\0"))
    struct.pack_into("<2I", data, 0x10, 0x200, 2)
    struct.pack_into("<3Q2I3Q2I", data, 0x200, 1 << 32, 8 * 4096, 0, 5, 5, 2 << 32, at - 8 * 4096, 8 * 4096, 1, 1)
    data[4096:] = random.Random(seed).randbytes(at - 4096)
    name = b"com.apple.dyld.cache.x86_64h\0"
    hashes = b"".join(hashlib.sha256(data[i * 4096:(i + 1) * 4096]).digest() for i in range(pages))
    first = 44 + len(name)
    cd = struct.pack(">9I4BI", 0xFADE0C02, first + len(hashes), 0x20100, 2, first, 44, 0, pages, at, 32, 2, 0, 12, 0) + name + hashes
    blob = struct.pack(">5I", 0xFADE0CC0, 20 + len(cd), 1, 0, 20) + cd
    struct.pack_into("<2Q", data, 0x28, at, len(blob))
    return bytes(data) + blob


PLUTIL = """import plistlib, sys
_, kind, _, to, name = sys.argv[1:]  # -convert KIND -o TO NAME
with open(name, "rb") as f:
    data = plistlib.dumps(plistlib.load(f), fmt=plistlib.FMT_XML if kind == "xml1" else plistlib.FMT_BINARY, sort_keys=False)
if to == "-":
    sys.stdout.buffer.write(data)
else:
    with open(to, "wb") as f:
        f.write(data)
"""


def standin(work, xcode):
    def put(path, data=None, mode=0o644):
        whole = work + path
        os.makedirs(os.path.dirname(whole), exist_ok=True)
        with open(whole, "wb") as f:
            f.write(path.encode() if data is None else data)
        os.chmod(whole, mode)

    def program(name, text):
        put("/bin/" + name, ("#!/bin/bash\n" + text).encode(), 0o755)

    dev, lib = "/mac/Applications/Xcode_16.4.app/Contents/Developer", "/mac/Library/Developer"
    for p in ("/usr/bin/xcodebuild", "/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc", "/Documentation/left-out"):
        put(dev + p, mode=0o755)
    for p in ("iPhoneOS", "iPhoneSimulator", "MacOSX", "WatchOS"):
        put("%s/Platforms/%s.platform/Developer/SDKs/%s.sdk/SDKSettings.json" % (dev, p, p))
        os.symlink(p + ".sdk", work + "%s/Platforms/%s.platform/Developer/SDKs/%s1.sdk" % (dev, p, p))
    put("/mac/Applications/Xcode_16.4.app/Contents/Info.plist")
    put("/mac/Applications/Xcode_16.4.app/Contents/Applications/left-out")
    os.symlink("Xcode_16.4.app", work + "/mac/Applications/Xcode.app")
    put(lib + "/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl", mode=0o755)
    put(lib + "/CoreSimulator/Profiles/DeviceTypes/iPhone 16.simdevicetype/Contents/Info.plist")
    put("/mac/Library/Preferences/com.apple.dt.Xcode.plist")
    for p in ("MobileDevice", "CoreTypes.1", "XcodeSystemResources"):
        put("/mac/Library/Apple/System/Library/Receipts/com.apple.pkg.%s.plist" % p)
        put("/mac/var/db/receipts/com.apple.pkg.%s.plist" % p)
    put("/mac/var/db/receipts/com.apple.pkg.Other.plist")
    put("/mac/usr/lib/dyld", mode=0o755)
    put("/mac/System/Library/dyld/dyld_shared_cache_x86_64h", cache(1))
    put("/mac/System/Library/dyld/aot_shared_cache")
    for p in open(xcode + "/added.txt").read().split("\n"):
        if p and "CoreMIDI" not in p:
            put("/mac" + p + ("" if re.match(r"/usr/|.*\.plist", p) else "/Resources/Info.plist"), mode=0o755)
    put("/mac" + RUNTIME + RUNTIMES + "/iOS 18.5.simruntime/Contents/Info.plist")

    system = "/recovery/System/Library/"
    jobs = {"LaunchDaemons": {}, "LaunchAgents": {}}
    for folder, label in (("LaunchDaemons", "configd"), ("LaunchDaemons", "bluetoothd"), ("LaunchAgents", "WindowServer")):
        name = "%s/com.apple.%s.plist" % (folder, label)
        job = {"Label": "com.apple." + label, "Program": "/usr/libexec/" + label, "RunAtLoad": True, "MachServices": {label: True}}
        jobs[folder]["/System/Library/" + name] = job
        put(system + name, plistlib.dumps(job))
    put(system + "xpc/launchd.plist", plistlib.dumps(jobs, fmt=plistlib.FMT_BINARY))
    put(system + "CoreServices/SystemVersion.plist", b"<key>ProductBuildVersion</key>\n<string>STANDIN</string>\n")
    put(system + "dyld/dyld_shared_cache_x86_64h", cache(2))
    put(system + "Templates/Data/private/var/root/file")
    for p in ("/sbin/launchd", "/usr/bin/true", "/usr/lib/dyld", "/usr/libexec/cc_fips_test", "/System/Library/Filesystems/apfs.fs/apfs_boot_util"):
        put("/recovery" + p, mode=0o755)
    for p in ("uvm-pid1", "uvm-init"):
        put("/guest/" + p, mode=0o755)

    os.mkdir(work + "/home")
    program("sw_vers", "echo STANDIN\n")
    program("mount", "echo /dev/disk9s1 on '%s/mac%s' '(apfs)'\n" % (work, RUNTIME))
    program("diskutil", "echo '   APFS Physical Store: disk8s1'\n")
    put("/bin/plutil", ("#!%s\n%s" % (sys.executable, PLUTIL)).encode(), 0o755)
    program("ditto", 'mkdir -p "$(dirname "$2")"; cp -R "$1" "$2"\n')
    program("dd", 'printf "%s\\n" "$@" > device-copy\n')
    program("xcrun", r'''shift
if [ "$1" = --set ]; then set=$2; shift 2; elif [ "$1" = runtime ]; then set=; else echo "the user's own Simulators" >&2; exit 1; fi
case $1 in
  create) mkdir -p "$set/DEVICE/data"; echo set > "$set/device_set.plist"; echo DEVICE ;;
  runtime)
    c=$HOST_ROOT/Library/Developer/CoreSimulator/Caches/dyld/STANDIN/com.apple.CoreSimulator.SimRuntime.iOS-18-5.22F77
    mkdir -p "$c"; echo cache > "$c/dyld_sim_shared_cache_x86_64" ;;
  spawn) echo "PID Status Label" ;;
esac
''')
    program("hdiutil", r'''case $1 in
  create) for last; do :; done; case " $* " in *" UDTO "*) f=$last.cdr ;; *) f=$last.dmg ;; esac; echo "$*" > "$f" ;;
  attach) echo "/dev/disk7" ;;
esac
''')


def disks(work, xcode, vmm):
    hostfs = runpy.run_path(vmm + "/hostbase/test_hostfs.py")
    out = work + "/out/"

    def read(folder):
        """The disk's paths: contents, a link's target, or None for a folder."""
        disk = hostfs["flat"](out + folder + "/disk.map")
        copy = out + folder + "/disk.img"
        assert not os.path.exists(copy) or disk == open(copy, "rb").read(), folder + ": the copy differs from the map"
        return {path: data for path, _, data in hostfs["Volume"](disk).tree()}

    class Layer:
        def __init__(self, name):
            got = dict(t.split("=", 1) for t in shlex.split(open(out + "layers/%s.vm" % name).read()))
            self.base, self.work, self.memory = got["BASE"], got["WORK"], got["MEM"]
            self.disks = [d.split(":")[0].replace("/disk.map", "") for d in got["DISKS"].split()]
            self.names = [re.sub(r"^disks/|-[0-9a-f]{12}$", "", d) for d in self.disks]

    compile_, build, simulator, mapped = (Layer(n) for n in ("compile", "build", "simulator", "map"))
    assert compile_.names == ["uvmxcode"] and build.names == ["uvmxcode", "uvmbuild", "uvmsim", "/dev/rdisk8"], build.names
    assert simulator.names == ["uvmxcode", "uvmbuild", "uvmsim", "/dev/rdisk8"], simulator.names
    assert mapped.names == ["uvmxcode", "uvmbuild", "uvmsim", "ios"], mapped.names
    assert compile_.disks[0] == build.disks[0] == simulator.disks[0] and build.disks[1] == simulator.disks[1], "disks aren't shared"
    assert build.base == simulator.base != compile_.base, "bases"
    assert build.work == compile_.work == "disks/uvmwork.img" and simulator.work.endswith("/simulator/work.dmg") and build.memory == "6G"

    developer = "/Xcode.app/Contents/Developer"
    x, b, s = read(simulator.disks[0]), read(simulator.disks[1]), read(simulator.disks[2])
    assert developer + "/usr/bin/xcodebuild" in x and x[developer + "/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS1.sdk"] == b"iPhoneOS.sdk"
    assert "/bin/withsdk" in x and "/uvm-layer.json" in x and not any("left-out" in p or "WatchOS" in p for p in x)
    assert {"/guest/ready.sh", "/guest/setup.sh", "/guest/mounts.sh", "/add/com.apple.dt.Xcode.plist", "/add/Receipts/com.apple.pkg.CoreTypes.1.plist",
            "/add/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl"} <= set(b)
    assert "/add/receipts-db/com.apple.pkg.CoreTypes.1.plist" in b and "/add/receipts-db/com.apple.pkg.Other.plist" not in b
    assert s["/caches/dyld/STANDIN/com.apple.CoreSimulator.SimRuntime.iOS-18-5.22F77/dyld_sim_shared_cache_x86_64"] == b"cache\n"
    assert RUNTIMES + "/iOS 18.5.simruntime/Contents/Info.plist" in read(mapped.disks[3])

    plain, base, tested = read(compile_.base), read(build.base), read("all")
    libraries, configd = "/System/Library/dyld/dyld_shared_cache_x86_64h", "/System/Library/LaunchDaemons/com.apple.configd.plist"
    mobile = "/System/Library/PrivateFrameworks/MobileDevice.framework"
    assert plain["/uvm"] == base["/uvm"] == b"Volumes/uvmwork" and tested["/uvm"] == b"Volumes/uvmdev"
    assert base[libraries] == tested[libraries] != plain[libraries] and "/System/Library/dyld/aot_shared_cache" not in base
    assert base["/usr/lib/dyld"] == b"/mac/usr/lib/dyld" and plain["/usr/lib/dyld"] == b"/recovery/usr/lib/dyld"
    assert base[mobile + "/Resources/Info.plist"].startswith(b"/mac/Library/Apple/") and mobile not in plain and "/usr/bin/xcrun" not in plain
    assert b"/MobileDevice.framework" in base["/usr/local/uvm/xcode-links"]
    jobs = plistlib.loads(base["/System/Library/xpc/launchd.plist"])["LaunchDaemons"]
    assert configd in jobs and "RunAtLoad" not in jobs[configd] and configd.replace("configd", "bluetoothd") not in jobs
    ours = {p for p in tested if p.startswith("/usr/local/uvm/") and p.endswith((".sh", "/uvm-adduser"))}
    assert "/usr/local/uvm/setup.sh" in ours and set(tested) - ours == set(base), "the layers' base differs from mkmap.sh's: %s" % sorted(set(tested) - ours ^ set(base))[:9]
    assert set(x) | {p for p in b if p.startswith("/add")} | set(s) == set(read("xcode")), "mkmap.sh's one disk differs from the layers' three"
    print("disks: made from stand-ins, read back, copies equal to their maps")


{"manifests": manifests, "standin": standin, "disks": disks}[sys.argv[1]](*sys.argv[2:])
