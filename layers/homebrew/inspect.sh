#!/bin/bash
# inspect.sh LAYER, on Linux: how Homebrew treats root and missing developer tools, and how many packages it still has for Intel Macs.
b=$1/Homebrew/Library/Homebrew
grep -n "dockerenv\|containerenv\|as root" -r "$b/brew.sh" "$b/utils" "$b/cmd"/*.sh 2> /dev/null | head -20
grep -n "x86_64\|Intel\|intel\|minimum_version\|HOMEBREW_MACOS_OLDEST" "$b/brew.sh" "$b/extend/os/mac/diagnostic.rb" "$b/extend/os/mac/hardware.rb" | head -30
grep -n "def fatal_preinstall_checks" -A12 "$b/diagnostic.rb" "$b/extend/os/mac/diagnostic.rb" | head -40
grep -n "xcode-select\|xcrun\|CommandLineTools" "$b/brew.sh" "$b/cmd/vendor-install.sh" "$b/install.rb" "$b/extend/os/mac/install.rb" 2> /dev/null | head
echo "-- how Homebrew decides that developer tools are there, and which bottles it takes"
(cd "$b" && sed -n '/module CLT/,$p' os/mac/xcode.rb | head -330
grep -n -A14 "def self.installed\|def installed?" development_tools.rb extend/os/mac/development_tools.rb
grep -n -B3 -A32 "older_compatible_tag" extend/os/mac/utils/bottles.rb
grep -rn -A12 "def check_for_installed_developer_tools" diagnostic.rb extend/os/mac/diagnostic.rb)
curl -fsSL --retry 3 https://formulae.brew.sh/api/formula.json -o /tmp/formula.json
python3 -I - <<'PY'
import collections, json
f = json.load(open("/tmp/formula.json"))
tags = collections.Counter(t for x in f for t in x["bottle"].get("stable", {}).get("files", {}))
print("bottles by system, of %d formulae:" % len(f), dict(tags.most_common(16)))
intel = ("tahoe", "sequoia", "sonoma", "ventura", "monterey", "all", "golden_gate")
for n in ("jq", "wget", "git", "openssl@3", "python@3.14", "node", "cmake", "ffmpeg", "gh", "coreutils", "postgresql@18", "imagemagick", "swiftlint", "xcbeautify", "carthage"):
    x = next((x for x in f if x["name"] == n), None)
    if x:
        files = x["bottle"].get("stable", {}).get("files", {})
        print(n, x["versions"]["stable"], {t: files[t]["cellar"] for t in files if t in intel})
def usable(name, tags, seen):
    if name in seen:
        return True
    seen.add(name)
    x = by.get(name)
    return bool(x) and bool(tags & set(x["bottle"].get("stable", {}).get("files", {}))) and all(usable(d, tags, seen) for d in x["dependencies"])


by = {x["name"]: x for x in f}
old = {"sequoia", "sonoma", "ventura", "monterey", "big_sur", "catalina", "all"}
known = "jq yq tree htop tmux fzf ripgrep fd bat wget curl gnu-sed coreutils cocoapods fastlane swiftlint swiftformat xcodegen xcbeautify carthage mint tuist gh git-lfs maven gradle kotlin ffmpeg imagemagick protobuf cmake ninja ccache pkgconf autoconf automake libtool sqlite postgresql@17 redis nginx shellcheck shfmt actionlint awscli helm terraform go node python@3.13 ruby rust openjdk openssl@3 zlib xz zstd libyaml readline".split()
print("complete for Intel:", " ".join(n for n in known if usable(n, old, set())))
for what, tags in (("Intel, macOS 15", old), ("ARM, macOS 15", {"arm64_" + t for t in old} | {"all"})):
    print("%s: %d of %d formulae have a bottle, %d with everything they depend on" % (what, sum(bool(tags & set(x["bottle"].get("stable", {}).get("files", {}))) for x in f), len(f), sum(usable(n, tags, set()) for n in by)))
PY
