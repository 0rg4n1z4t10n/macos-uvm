#!/usr/bin/env python3
"""Find each tool's newest release and write layers/TOOL/sources.txt.

lock.py LAYERS_DIR [TOOL...]

A line of sources.txt: ARCH FILE SHA256 URL ORIGIN, where ORIGIN says who vouches for the checksum. Python tools and
Ruby gems are pinned by lock files of their own. GITHUB_TOKEN is used for GitHub's API if set.
"""
import hashlib, json, os, re, sys, time, urllib.error, urllib.request

ARCHES = ("x86_64", "arm64")


def get(url, headers=None):
    req = urllib.request.Request(url, headers={"User-Agent": "macos-uvm-layers", **(headers or {})})
    with urllib.request.urlopen(req, timeout=60) as r:
        return r.read()


def text(url):
    for wait in (2, 5, 10, 0):
        try:
            return get(url).decode()
        except urllib.error.HTTPError as e:
            if e.code < 500 or not wait:
                raise
            time.sleep(wait)


def release(repo, tag=None):
    token = os.environ.get("GITHUB_TOKEN")
    url = "https://api.github.com/repos/%s/releases/%s" % (repo, "tags/" + tag if tag else "latest")
    return json.loads(get(url, {"Authorization": "Bearer " + token} if token else {}))


def assets(repo, patterns, tag=None, sums=None, newest=False):
    """The release's version and one line for each architecture whose PATTERN (a regular expression) matches an asset."""
    rel = release(repo, tag)
    named = {a["name"]: a for a in rel["assets"]}
    listed = {}
    if sums:
        name = next(n for n in named if re.fullmatch(sums, n))
        for line in text(named[name]["browser_download_url"]).splitlines():
            m = re.match(r"([0-9a-f]{64})\s+\*?(\S+)", line)
            if m:
                listed[m.group(2)] = m.group(1)
    out = []
    for arch, pattern in patterns.items():
        fits = [n for n in named if re.fullmatch(pattern, n)]
        name = max(fits, key=lambda n: [int(x) for x in re.findall(r"\d+", n)]) if fits and newest else fits[0] if fits else None
        if not name:
            print("%s: no file for %s matches %s" % (repo, arch, pattern), file=sys.stderr)
            continue
        a = named[name]
        digest = (a.get("digest") or "").removeprefix("sha256:")
        origin = "maker" if name in listed else "github"
        if name in listed and digest and listed[name] != digest:
            sys.exit("%s: the maker's checksum of %s differs from GitHub's" % (repo, name))
        out.append((arch, name, listed.get(name) or digest, a["browser_download_url"], origin))
    return rel["tag_name"], out


def node():
    v = next(x["version"] for x in json.loads(text("https://nodejs.org/dist/index.json")) if x["lts"])
    base = "https://nodejs.org/dist/%s/" % v
    sums = {l.split()[1]: l.split()[0] for l in text(base + "SHASUMS256.txt").splitlines() if l}
    files = {"x86_64": "node-%s-darwin-x64.tar.xz" % v, "arm64": "node-%s-darwin-arm64.tar.xz" % v}
    return v, [(a, f, sums[f], base + f, "maker") for a, f in files.items() if f in sums]


def go():
    r = json.loads(text("https://go.dev/dl/?mode=json"))[0]
    names = {"amd64": "x86_64", "arm64": "arm64"}
    return r["version"], [(names[f["arch"]], f["filename"], f["sha256"], "https://go.dev/dl/" + f["filename"], "maker")
                          for f in r["files"] if f["os"] == "darwin" and f["kind"] == "archive"]


def rust():
    import tomllib
    m = tomllib.loads(text("https://static.rust-lang.org/dist/channel-rust-stable.toml"))
    out = []
    for arch, target in (("x86_64", "x86_64-apple-darwin"), ("arm64", "aarch64-apple-darwin")):
        for pkg in ("rustc", "rust-std", "cargo", "clippy-preview", "rustfmt-preview"):
            t = m["pkg"][pkg]["target"].get(target)
            if t and t["available"]:
                out.append((arch, t["xz_url"].rsplit("/", 1)[1], t["xz_hash"], t["xz_url"], "maker"))
    return m["pkg"]["rust"]["version"].split()[0], out


def java():
    v, j = assets("adoptium/temurin25-binaries", {"x86_64": r"OpenJDK25U-jdk_x64_mac_hotspot_.*\.tar\.gz", "arm64": r"OpenJDK25U-jdk_aarch64_mac_hotspot_.*\.tar\.gz"})
    return v, j


def python():
    v1, uv = assets("astral-sh/uv", {"x86_64": r"uv-x86_64-apple-darwin\.tar\.gz", "arm64": r"uv-aarch64-apple-darwin\.tar\.gz"})
    v2, py = assets("astral-sh/python-build-standalone", {
        "x86_64": r"cpython-3\.14\.\d+\+\d+-x86_64-apple-darwin-install_only_stripped\.tar\.gz",
        "arm64": r"cpython-3\.14\.\d+\+\d+-aarch64-apple-darwin-install_only_stripped\.tar\.gz"}, sums="SHA256SUMS")
    return "uv %s, Python %s" % (v1, py[0][1].split("-")[1] if py else "?"), uv + py


def git():
    v1, g = assets("desktop/dugite-native", {"x86_64": r"dugite-native-.*-macOS-x64\.tar\.gz", "arm64": r"dugite-native-.*-macOS-arm64\.tar\.gz"})
    v2, l = assets("git-lfs/git-lfs", {"x86_64": r"git-lfs-darwin-amd64-.*\.zip", "arm64": r"git-lfs-darwin-arm64-.*\.zip"}, sums="sha256sums.asc")
    return "git %s, LFS %s" % (v1, v2), g + l


def cc():
    d = json.loads(text("https://pypi.org/pypi/ziglang/json"))
    arch = {"x86_64.whl": "x86_64", "arm64.whl": "arm64"}
    return "zig " + d["info"]["version"], [(arch[k], f["filename"], f["digests"]["sha256"], f["url"], "maker") for f in d["urls"] for k in arch
                                           if "macosx" in f["filename"] and f["filename"].endswith(k)]


def basics():
    """Source archives, for basics/build.sh. GNU and rsync publish signatures, not checksums: the sum is of what was downloaded."""
    def newest(url, pattern):
        return max(set(re.findall(pattern, text(url))), key=lambda v: [int(x) for x in v.split(".")])

    rows = []
    for name, suffix in (("gzip", "xz"), ("make", "gz"), ("coreutils", "xz")):
        v = newest("https://ftp.gnu.org/gnu/%s/" % name, name + r"-(\d+\.\d+(?:\.\d+)?)\.tar\." + suffix + '"')
        rows.append((name, v, "https://ftp.gnu.org/gnu/%s/%s-%s.tar.%s" % (name, name, v, suffix), None))
    v = newest("https://download.samba.org/pub/rsync/src/", r"rsync-(\d+\.\d+\.\d+)\.tar\.gz\"")
    rows.append(("rsync", v, "https://download.samba.org/pub/rsync/src/rsync-%s.tar.gz" % v, None))
    rows.append(("bzip2", "1.0.8", "https://sourceware.org/pub/bzip2/bzip2-1.0.8.tar.gz", None))
    rows.append(("zip", "3.0", "https://downloads.sourceforge.net/infozip/zip30.tar.gz", None))
    for name, repo, pattern in (("xz", "tukaani-project/xz", r"xz-[\d.]+\.tar\.xz"), ("zstd", "facebook/zstd", r"zstd-[\d.]+\.tar\.gz")):
        v, a = assets(repo, {"source": pattern})
        rows.append((name, v.lstrip("v"), a[0][3], a[0][2]))
    with open(os.path.join(sys.argv[1], "basics", "sources.lock"), "w") as f:
        f.write("# Source code from its makers, for build.sh: NAME VERSION URL SHA256\n")
        for name, v, url, digest in rows:
            f.write("%s %s %s %s\n" % (name, v, url, digest or hashlib.sha256(get(url)).hexdigest()))
    return ", ".join("%s %s" % r[:2] for r in rows), []


def cmake():
    v, c = assets("Kitware/CMake", {"universal": r"cmake-[\d.]+-macos-universal\.tar\.gz"}, sums=r"cmake-[\d.]+-SHA-256\.txt")
    v2, n = assets("ninja-build/ninja", {"universal": r"ninja-mac\.zip"})
    return "CMake %s, Ninja %s" % (v, v2), c + n


def ruby():
    for tag in ("rubies", None):
        v, r = assets("spinel-coop/rv-ruby", {"x86_64": r"ruby-3\.4\.\d+\.(?!arm64)(?!.*linux).*\.tar\.gz", "arm64": r"ruby-3\.4\.\d+\.arm64_(?!linux).*\.tar\.gz"}, tag=tag, newest=True)
        if r:
            break
    return "Ruby " + re.search(r"\d+\.\d+\.\d+", r[0][1]).group(), r


def gems(name):
    """Ruby, the compiler that builds a few gems' C parts, and every gem that NAME's Gemfile.lock pins, for both kinds of Mac."""
    here = os.path.join(sys.argv[1], name, "Gemfile.lock")
    pinned = {}
    for line in open(here):
        m = re.match(r"    (\S+) \((\d[^\s-]*)(?:-(\S+))?\)$", line)
        if m and m.group(3) in (None, "x86_64-darwin", "arm64-darwin"):
            pinned.setdefault((m.group(1), m.group(2)), set()).add(m.group(3))
    out = []
    for (gem, version), platforms in sorted(pinned.items()):
        info = {l.split(" ", 1)[0]: re.search(r"checksum:([0-9a-f]{64})", l).group(1) for l in text("https://index.rubygems.org/info/" + gem).splitlines()
                if "checksum:" in l}
        for arch in ARCHES:
            special = version + "-" + arch + "-darwin"
            full = special if arch + "-darwin" in platforms else version
            line = (arch if platforms != {None} else "universal", "%s-%s.gem" % (gem, full), info[full], "https://rubygems.org/gems/%s-%s.gem" % (gem, full), "maker")
            if line not in out:
                out.append(line)
    version = next(v for g, v in pinned if g == name)
    return "%s %s" % (name, version), ruby()[1] + cc()[1] + out


def cocoapods():
    return gems("cocoapods")


def fastlane():
    return gems("fastlane")


def homebrew():
    rel = release("Homebrew/brew")
    tag = rel["tag_name"]
    source = "https://github.com/Homebrew/brew/archive/refs/tags/%s.tar.gz" % tag
    out = [("universal", "brew-%s.tar.gz" % tag, hashlib.sha256(get(source)).hexdigest(), source, "computed")]
    raw = "https://raw.githubusercontent.com/Homebrew/brew/%s/Library/Homebrew/vendor/" % tag
    version = text(raw + "portable-ruby-version").strip()
    for arch, name in (("x86_64", "x86_64"), ("arm64", "arm64")):
        try:
            v = dict(l.split("=", 1) for l in text(raw + "portable-ruby-%s-darwin" % name).splitlines() if "=" in l)
        except urllib.error.HTTPError as e:
            print("homebrew: no portable Ruby for %s: %s" % (arch, e), file=sys.stderr)
            continue
        sha = v["ruby_SHA"]
        out.append((arch, "portable-ruby-%s.%s.bottle.tar.gz" % (version, v["ruby_TAG"]), sha,
                    "https://ghcr.io/v2/homebrew/core/portable-ruby/blobs/sha256:" + sha, "maker"))
    return "Homebrew %s, portable Ruby %s" % (tag, version), out


TOOLS = {f.__name__: f for f in (node, go, rust, java, python, git, cc, basics, cmake, ruby, cocoapods, fastlane, homebrew)}

if __name__ == "__main__":
    where, failed = sys.argv[1], 0
    for name in sys.argv[2:] or TOOLS:
        try:
            version, lines = TOOLS[name]()
        except Exception as e:
            print("%s: %r" % (name, e), file=sys.stderr)
            failed = 1
            continue
        if not lines:
            print("%s: %s" % (name, version))
            continue
        os.makedirs(os.path.join(where, name), exist_ok=True)
        with open(os.path.join(where, name, "sources.txt"), "w") as f:
            f.write("# %s\n" % version)
            f.writelines(" ".join(l) + "\n" for l in lines)
        print("%s: %s, %d files" % (name, version, len(lines)))
    sys.exit(failed)
