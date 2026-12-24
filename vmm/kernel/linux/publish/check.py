#!/usr/bin/env python3
"""check.py TREE OBJECTS KERNEL...: stops a kernel from being published that one of Apple's 44 corecrypto headers without an open licence went into.

They must be nowhere in the source TREE the kernel was built from, by content, and no file the compiler read may be one of them."""
import hashlib
import pathlib
import re
import sys

LIST = pathlib.Path(__file__).resolve().parent / "apple-corecrypto-headers.sha256"
SOURCE = b"github.com/0rg4n1z4t10n/macos-uvm"


def closed_in(files):
    closed = dict(line.split() for line in LIST.read_text().splitlines())
    assert len(closed) == 44
    names = {f: closed.get(hashlib.sha256(f.read_bytes()).hexdigest()) for f in files}
    return {f"{f} is Apple's {name}" for f, name in names.items() if name}


def files_under(folder):
    return [f for f in pathlib.Path(folder).rglob("*") if f.is_file() and not f.is_symlink()]


def files_read(objects):
    """Every file the compiler read, from the lists it leaves next to its output."""
    read, lists = set(), list(pathlib.Path(objects).rglob("*.d"))
    for d in lists:
        for name in re.split(r"[\s\\]+", d.read_text(errors="replace")):
            f = d.parent / name.rstrip(":")
            if name and f.is_file():
                read.add(f.resolve())
    assert len(lists) > 500, "too few lists of what the compiler read"
    return read


def main():
    tree, objects, *kernels = map(pathlib.Path, sys.argv[1:])
    read = files_read(objects)
    crypto = sum("corecrypto" in f.parts for f in read)
    assert crypto > 40, "too few corecrypto files among what the compiler read"
    bad = closed_in({*files_under(tree), *read})
    bad |= {f"{k} doesn't say where its source is" for k in kernels if SOURCE not in k.read_bytes()}
    print("\n".join(sorted(bad)) or f"{len(read)} files read by the compiler, {crypto} of corecrypto, none of Apple's 44")
    return bool(bad)


if __name__ == "__main__":
    sys.exit(main())
