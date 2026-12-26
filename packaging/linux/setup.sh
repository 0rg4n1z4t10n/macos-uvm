# shellcheck shell=bash
# Sourced by scripts/package.sh on Linux: this folder's bin in place of a Mac's tools.
#   ZIG          zig 0.15.2 (default: python3 -m pip install ziglang==0.15.2)
#   SWIFT_PARTS  folder with uvm, uvm-agent and uvm-vmm from a Mac's build of the same Swift sources (swift-parts.py)
export TREE=$PWD PATH=$PWD/packaging/linux/bin:$PATH
export ZIG=${ZIG:-$(python3 -c 'import os, ziglang; print(os.path.join(os.path.dirname(ziglang.__file__), "zig"))')}
[ -f "${SWIFT_PARTS:?}/uvm" ] || { echo "no Swift programs in $SWIFT_PARTS" >&2; exit 1; }
export SWIFT_PARTS
command -v mformat > /dev/null || { echo "mtools is missing" >&2; exit 1; }
python3 - <<'PY'
import json, pathlib, subprocess
for pin in json.load(open("Package.resolved"))["pins"]:
    folder = pathlib.Path(".build/checkouts", pathlib.Path(pin["location"]).name.removesuffix(".git"))
    if not folder.exists():
        git = ["git", "-C", str(folder)]
        subprocess.run(["git", "init", "-q", str(folder)], check=True)
        subprocess.run(git + ["fetch", "-q", "--depth", "1", pin["location"], pin["state"]["revision"]], check=True)
        subprocess.run(git + ["checkout", "-q", "FETCH_HEAD"], check=True)
PY
