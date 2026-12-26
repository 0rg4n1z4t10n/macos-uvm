#!/usr/bin/env python3
"""swift-parts.py OUT [--nearest]: uvm, uvm-agent and uvm-vmm into OUT, from the newest PKG that a Mac built from the same Swift sources.

It looks through the PKGs among this repository's artifacts on GitHub, for which GITHUB_REPOSITORY and GH_TOKEN have to be set. --nearest takes the newest PKG when none fits:
the result then serves to check the rest of a PKG. Prints "same SHA" or "nearest SHA"; without either it exits with 3, and a Mac has to compile them."""
import io
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import urllib.error
import urllib.request
import zipfile

sys.dont_write_bytecode = True
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
import pkg  # noqa: E402

SOURCES = ("Sources", "Package.swift", "Package.resolved", "Resources", "vmm/launcher")
ARTIFACTS = ("macos-uvm-pkg", "release-pkg")
PROGRAMS = ("bin/uvm", "libexec/macos-uvm/uvm-agent", "libexec/macos-uvm/uvm-vmm")
API = "https://api.github.com/repos/%s/" % os.environ["GITHUB_REPOSITORY"]


class Stay(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *_):
        return None


def ask(path):
    request = urllib.request.Request(API + path, headers={"Authorization": "Bearer " + os.environ["GH_TOKEN"], "Accept": "application/vnd.github+json"})
    return urllib.request.build_opener(Stay).open(request, timeout=60)


def download(number):
    """The token is for GitHub alone, not for the place that it sends us to."""
    try:
        return ask("actions/artifacts/%d/zip" % number).read()
    except urllib.error.HTTPError as answer:
        if answer.code != 302:
            raise
        return urllib.request.urlopen(answer.headers["Location"], timeout=120).read()


def sources(commit):
    listed = {entry["path"]: entry["sha"] for entry in json.load(ask("git/trees/" + commit))["tree"]}
    listed.update({"vmm/" + entry["path"]: entry["sha"] for entry in json.load(ask("git/trees/" + listed["vmm"]))["tree"]} if "vmm" in listed else {})
    return [listed.get(name) for name in SOURCES]


def main():
    out, nearest = pathlib.Path(sys.argv[1]), "--nearest" in sys.argv[2:]
    here = [subprocess.run(["git", "rev-parse", "HEAD:" + name], check=True, capture_output=True, text=True).stdout.strip() for name in SOURCES]
    found = [a for name in ARTIFACTS for a in json.load(ask("actions/artifacts?per_page=30&name=" + name))["artifacts"] if not a["expired"]]
    found.sort(key=lambda a: a["created_at"], reverse=True)
    chosen, kind = next((a for a in found if sources(a["workflow_run"]["head_sha"]) == here), None), "same"
    if not chosen and nearest and found:
        chosen, kind = found[0], "nearest"
    if not chosen:
        print("no PKG from the same Swift sources")
        sys.exit(3)
    with zipfile.ZipFile(io.BytesIO(download(chosen["id"]))) as packed, tempfile.TemporaryDirectory() as folder:
        name = next(name for name in packed.namelist() if name.endswith(".pkg"))
        files = pkg.payload(pkg.read(packed.extract(name, folder))["component.pkg/Payload"])
    out.mkdir(parents=True, exist_ok=True)
    for program in PROGRAMS:
        path = out / program.rsplit("/", 1)[-1]
        path.write_bytes(files["./usr/local/" + program][1])
        path.chmod(0o755)
    print(kind, chosen["workflow_run"]["head_sha"])


if __name__ == "__main__":
    main()
