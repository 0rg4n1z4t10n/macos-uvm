#!/usr/bin/env python3
"""Prints the copyright and licence notices at the top of the C files in FOLDER, each once, with the files it covers."""
import pathlib
import re
import sys

root = pathlib.Path(sys.argv[1])
notices = {}
for path in sorted(p for p in root.rglob("*") if p.suffix in (".c", ".h", ".S")):
    for comment in re.findall(r"/\*.*?\*/", path.read_text(errors="replace"), re.S):
        if re.search(r"copyright (\(c\)|\d{4})", comment, re.I):
            lines = [re.sub(r"^\s*(/\*[-*]*|\*+/|\*)? ?", "", line).replace("*/", "").rstrip() for line in comment.splitlines()]
            lines = [line for line in lines if not line.startswith(("$FreeBSD", "SPDX-"))]
            notices.setdefault("\n".join(lines).strip(), []).append(str(path.relative_to(root)))
for notice, files in notices.items():
    print(", ".join(files), notice, "-" * 72, sep="\n\n", end="\n\n")
