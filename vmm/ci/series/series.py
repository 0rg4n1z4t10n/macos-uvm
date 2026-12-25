#!/usr/bin/env python3
"""Another project's sources as a commit and a series of patches, instead of a copy of its files.

series.py make LIST TREE OUT    write the patches that lead from the commit to TREE, one for each [[patch]] of LIST
series.py apply LIST OUT DEST   the commit's files with OUT's patches applied, in DEST
series.py prove LIST TREE       do both in a temporary folder and compare the result with TREE, byte for byte

LIST is a TOML file such as hyperkit.toml. Files of TREE that the project doesn't have are ours: they stay out of the patches.
A file belongs to one [[patch]] only, so the patches never touch the same lines; the program compiles with all of them.
UVM_SERIES_CACHE keeps what was fetched (default: ~/.cache/uvm-series).
"""
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import tomllib

QUIET = {**os.environ, "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_SYSTEM": "/dev/null"}


def git(folder, *words, **options):
    return subprocess.run(["git", "-C", str(folder), *words], check=True, capture_output=True, **options).stdout


def fetched(source):
    """A bare repository that holds the commit. Git names a commit by its content, so its name is the checksum."""
    root = pathlib.Path(os.environ.get("UVM_SERIES_CACHE") or pathlib.Path.home() / ".cache/uvm-series")
    store, commit = root / source["commit"], source["commit"]
    if store.is_dir():
        return store
    root.mkdir(parents=True, exist_ok=True)
    problems = []
    for url in source["urls"]:
        part = pathlib.Path(tempfile.mkdtemp(dir=root))
        try:
            git(part, "init", "-q", "--bare")
            git(part, "fetch", "-q", "--depth", "1", url, commit)
            git(part, "fsck", "--no-dangling")
            git(part, "cat-file", "-e", commit + "^{commit}")
        except subprocess.CalledProcessError as error:
            problems.append("%s: %s" % (url, error.stderr.decode(errors="replace").strip()))
            shutil.rmtree(part)
            continue
        try:
            part.rename(store)
        except OSError:
            shutil.rmtree(part)
        return store
    sys.exit("series.py: %s can't be had:\n%s" % (commit, "\n".join(problems)))


def unpack(source, dest):
    """The project's files, without those that aren't used."""
    store, prefix = fetched(source), source["path"].rstrip("/") + "/"
    dest.mkdir(parents=True)
    archive = git(store, "archive", "%s:%s" % (source["commit"], prefix.rstrip("/")))
    subprocess.run(["tar", "-x", "-C", str(dest)], input=archive, check=True)
    for name in source["unused"]:
        (dest / name).unlink()


def files(folder):
    return {str(path.relative_to(folder)) for path in folder.rglob("*") if path.is_file() and ".git" not in path.relative_to(folder).parts}


def same(a, b):
    return a.read_bytes() == b.read_bytes() and os.access(a, os.X_OK) == os.access(b, os.X_OK)


def make(listing, tree, out):
    source = listing["source"]
    out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as name:
        base, work = pathlib.Path(name, "base"), pathlib.Path(name, "work")
        unpack(source, base)
        shutil.copytree(base, work)
        missing = sorted(files(base) - files(tree))
        if missing:
            sys.exit("series.py: not in %s, so name them under unused: %s" % (tree, " ".join(missing)))
        left = {path for path in files(base) if not same(base / path, tree / path)}
        git(work, "init", "-q", env=QUIET)
        git(work, "add", "-Af", ".", env=QUIET)
        for old in out.glob("*.patch"):
            old.unlink()
        for number, patch in enumerate(listing["patch"], 1):
            unknown = [path for path in patch["files"] if not (base / path).is_file()]
            if unknown:
                sys.exit("series.py: %s: not a file of the project: %s" % (patch["name"], " ".join(unknown)))
            for path in left & set(patch["files"]):
                shutil.copy(tree / path, work / path)
                left.discard(path)
            changes = git(work, "-c", "core.quotePath=false", "diff", "--no-ext-diff", "--full-index", "--binary", "--no-renames", "--diff-algorithm=myers", env=QUIET)
            if not changes:
                print("series.py: nothing to do for %s" % patch["name"])
                continue
            (out / ("%02d-%s.patch" % (number, patch["name"]))).write_bytes(("%s\n\n" % patch["why"].strip()).encode() + changes)
            git(work, "add", "-Af", ".", env=QUIET)
        if left:
            sys.exit("series.py: changed, but in none of the patches: " + " ".join(sorted(left)))


def apply(listing, out, dest):
    unpack(listing["source"], dest)
    git(dest, "init", "-q", env=QUIET)
    patches = sorted(out.glob("*.patch"))
    try:
        for patch in patches:
            git(dest, "apply", "--whitespace=nowarn", str(patch.resolve()), env=QUIET)
    except subprocess.CalledProcessError as error:
        sys.exit("series.py: %s doesn't apply: %s" % (patch.name, error.stderr.decode(errors="replace").strip()))
    shutil.rmtree(dest / ".git")
    return patches


def prove(listing, tree):
    with tempfile.TemporaryDirectory() as name:
        out, dest = pathlib.Path(name, "patches"), pathlib.Path(name, "tree")
        make(listing, tree, out)
        patches = apply(listing, out, dest)
        got = files(dest)
        different = sorted(path for path in got if not (tree / path).is_file() or not same(dest / path, tree / path))
        if different:
            sys.exit("series.py: not the same as in %s: %s" % (tree, " ".join(different)))
        total = sum(len(patch.read_bytes().splitlines()) for patch in patches)
        print("the same, byte for byte: %d files, %d patches of %d lines; %d files of our own stay as they are"
              % (len(got), len(patches), total, len(files(tree) - got)))


def main():
    words = sys.argv[1:]
    if len(words) != {"make": 4, "apply": 4, "prove": 3}.get(words[0] if words else ""):
        sys.exit(__doc__)
    listing = tomllib.loads(pathlib.Path(words[1]).read_text())
    {"make": make, "apply": apply, "prove": prove}[words[0]](listing, *map(pathlib.Path, words[2:]))


if __name__ == "__main__":
    main()
