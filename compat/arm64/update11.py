#!/usr/bin/env python3
"""update11.py VERSION OUT: the kernels and drivers of a macOS 11 that comes only as a whole update, into the folder OUT, and which parts of the update hold them. Names and sizes only in what it prints."""
import collections, concurrent.futures, importlib.util, json, os, plistlib, re, sys, time, zipfile

here = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("whole", os.path.join(here, "..", "whole", "whole-macos.py"))
whole = importlib.util.module_from_spec(spec)
spec.loader.exec_module(whole)
whole.SMALL = re.compile(r"System/Library/(Kernels|Extensions)(/|$)")


def one(job):
    return whole.unpack(job)[1:3]


if __name__ == "__main__":
    url, out, start = whole.address(sys.argv[1]), os.path.abspath(sys.argv[2]), time.time()
    os.makedirs(out)
    remote = whole.cache.Remote(url)
    z = zipfile.ZipFile(remote)
    print("the update: %.2f GB in %d files" % (remote.size / 1e9, len(z.namelist())))
    manifest = plistlib.loads(z.read(next(n for n in z.namelist() if n.endswith("BuildManifest.plist"))))
    print("macOS", manifest["ProductVersion"], manifest["ProductBuildVersion"], "for", sorted({i["Info"]["DeviceClass"] for i in manifest["BuildIdentities"]}))
    m = next(i for i in manifest["BuildIdentities"] if i["Info"]["DeviceClass"].lower() == "j274ap")["Manifest"]
    held = {n.rsplit("/", 1)[-1]: z.getinfo(n).file_size for n in z.namelist()}
    for key in sorted(m):
        path = m[key].get("Info", {}).get("Path", "")
        if re.search("RamDisk|BaseSystem|TrustCache|KernelCache|^OS$", key):
            print("  %-28s %-60s %s" % (key, path, held.get(path.rsplit("/", 1)[-1], "not in the update")))
    print("  disks and lists there:", [(n, s) for n, s in held.items() if n.endswith((".dmg", ".trustcache", ".aea"))][:20])
    names = [n for n in z.namelist() if re.search(r"payloadv2/payload\.\d+$", n)]
    with concurrent.futures.ThreadPoolExecutor(16) as many:
        first = list(many.map(lambda n: whole.first_name(z, remote, n), names))
    names = [n for n, f in zip(names, first) if not whole.OTHERS.match(f)]
    part, holds = collections.Counter(), {}
    with concurrent.futures.ProcessPoolExecutor(os.cpu_count()) as pool:
        for name, (took, read) in zip(names, pool.map(one, [(url, n, out, True, True, False) for n in names])):
            if any(k == "F" for _, k, *_ in took):
                part[name] = z.getinfo(name).file_size
            for path, k, *_ in took:
                if k == "F":
                    holds[path] = name, z.getinfo(name).file_size
                if k == "F" and path.startswith("System/Library/Kernels/"):
                    print("  ", path, name.rsplit("/", 1)[-1])
    json.dump(holds, open(out + ".parts", "w"))
    print("%d of %d parts hold drivers or kernels, %.2f GB together, in %.0f s" % (len(part), len(names), sum(part.values()) / 1e9, time.time() - start))
