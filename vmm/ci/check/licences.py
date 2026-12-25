#!/usr/bin/env python3
"""licences.py TREE: checks REUSE.toml, the list of the files that aren't Apache-2.0. Prints "path: problem" lines.

A file counts as Apache-2.0 unless it is listed. It has to be listed when it holds somebody else's notice, changes another project's
files (patches), or shares much code with a listed file. A listed file names its source and keeps its notice.
licences.py --ours [BASE] TREE: for each file adapted from HyperKit, the lines added and taken away since the commit that brought it in.
"""
import pathlib
import re
import subprocess
import sys
import tomllib

NOTICE = re.compile(r"copyright (\(c\)|©|\d{4})|redistributions? of source code must|SPDX-License-Identifier: (?!Apache-2\.0)", re.I)
TEXT = (".md", ".txt", ".toml", ".json", ".csv", ".yml", ".yaml", ".resolved")
CODE = (".c", ".h", ".S", ".m", ".cpp")
HYPERKIT = "e59bffa5"
SHARED = 10


def git(tree, *words):
    return subprocess.run(["git", "-C", str(tree), *words], capture_output=True, text=True, check=True).stdout


def lines(path):
    """The lines that say something of their own: long ones, without comments and includes."""
    found = (re.sub(r"\s+", "", line) for line in path.read_text(errors="replace").splitlines())
    return {line for line in found if len(line) > 28 and not line.startswith(("#include", "*", "//", "/*"))}


def listed(tree):
    files = {}
    for entry in tomllib.loads((tree / "REUSE.toml").read_text())["annotations"]:
        paths = entry["path"] if isinstance(entry["path"], list) else [entry["path"]]
        for path in paths:
            if path != "**":
                files[path] = entry
    return files


def check(tree, tracked):
    others, problems = listed(tree), []
    for path, entry in others.items():
        if "*" in path:
            problems.append("REUSE.toml: %s: name each file" % path)
        if "https://" not in entry.get("SPDX-FileComment", "") and "vmm/hv/src" not in entry.get("SPDX-FileComment", ""):
            problems.append("REUSE.toml: %s: SPDX-FileComment has to name its source" % path)
        if entry["SPDX-FileCopyrightText"] == "see each file" and (tree / path).is_file() and not NOTICE.search((tree / path).read_text(errors="replace")):
            problems.append("%s: has lost its authors' notice" % path)
    adapted = {path: lines(tree / path) for path in others if path.endswith(CODE) and (tree / path).is_file()}
    top = {path.split("/")[0] for path in tracked} | {"arm64-boot-test", "packaging", "scripts"}
    for path in tracked:
        file = tree / path
        if path in others or not file.is_file() or path.endswith(TEXT) or path.startswith(("packaging/licenses/", "LICENSE")):
            continue
        text = file.read_text(errors="replace")
        if path.endswith((".patch", ".diff")):
            foreign = {name for name in re.findall(r"^\+\+\+ b/(\S+)", text, re.M) if name.split("/")[0] not in top}
            if foreign:
                problems.append("%s: changes another project's %s: list it in REUSE.toml" % (path, sorted(foreign)[0]))
        elif path.endswith(CODE + (".swift", ".go", ".nasm", ".nasmb", ".inf", ".dsc", ".fdf", ".dec", ".pl", ".rb", ".s")):
            notice = NOTICE.search("\n".join(text.splitlines()[:60]))
            if notice and "macos-uvm authors" not in text:
                problems.append("%s: holds a notice (%s): list it in REUSE.toml with its source" % (path, notice.group(0)))
            elif path.endswith(CODE):
                own = lines(file)
                source, shared = max(((name, len(own & theirs)) for name, theirs in adapted.items()), key=lambda pair: pair[1], default=("", 0))
                if shared >= SHARED:
                    problems.append("%s: %d lines are the same as in %s: moved code keeps its licence, list it in REUSE.toml" % (path, shared, source))
    return problems


def ours(tree, base):
    there = set(git(tree, "ls-tree", "-r", "--name-only", base).splitlines())
    table = [row.split("\t") for row in git(tree, "diff", "--numstat", "--no-renames", base, "--", *sorted(there & set(listed(tree)))).splitlines()]
    for added, removed, path in sorted(table, key=lambda row: -int(row[0])):
        if (tree / path).is_file():
            print("%5s %5s %5d %s" % (added, removed, len((tree / path).read_text(errors="replace").splitlines()), path))


if __name__ == "__main__":
    words = sys.argv[1:]
    if words[0] == "--ours":
        ours(pathlib.Path(words[-1]), words[1] if len(words) == 3 else HYPERKIT)
    else:
        folder = pathlib.Path(words[0])
        found = check(folder, words[1:] or git(folder, "ls-files").splitlines()) if (folder / "REUSE.toml").is_file() else []
        print("\n".join(found), end="\n" if found else "")
