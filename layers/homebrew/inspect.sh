#!/bin/bash
# inspect.sh LAYER, on Linux: how Homebrew treats root and missing developer tools, and how many packages it still has for Intel Macs.
b=$1/Homebrew/Library/Homebrew
grep -n "dockerenv\|containerenv\|as root" -r "$b/brew.sh" "$b/utils" "$b/cmd"/*.sh 2> /dev/null | head -20
grep -n "x86_64\|Intel\|intel\|minimum_version\|HOMEBREW_MACOS_OLDEST" "$b/brew.sh" "$b/extend/os/mac/diagnostic.rb" "$b/extend/os/mac/hardware.rb" | head -30
grep -n "def fatal_preinstall_checks" -A12 "$b/diagnostic.rb" "$b/extend/os/mac/diagnostic.rb" | head -40
grep -n "xcode-select\|xcrun\|CommandLineTools" "$b/brew.sh" "$b/cmd/vendor-install.sh" "$b/install.rb" "$b/extend/os/mac/install.rb" 2> /dev/null | head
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
PY
