#!/usr/bin/env python3
"""private.py TREE: looks through all tracked files for what could name a person: a home folder, an email address outside licence texts
and credits, data that programs hide in pictures, and scripts that ask a Mac for its serial number or its address on the internet. Prints "path:line: what", never the find itself, because CI logs are public."""
import pathlib
import re
import struct
import subprocess
import sys
import tomllib

HOME = re.compile(r"(?<![\w}$.])/(?:Users|home)/([A-Za-z0-9._-]+)")
NOBODY = {"runner", "admin", "root", "Shared", "sshd", "linuxbrew", "user", "me", "you", "someone", "a", "try", "guest"}
MAIL = re.compile(r"(?<![\w.%+-])([A-Za-z0-9][\w.%+-]*)@((?:[A-Za-z0-9-]+\.)+([A-Za-z]{2,}))\b")
NOT_A_DOMAIN = {"png", "jpg", "svg", "js", "ts", "py", "sh", "yml", "json", "md"}
CREDITS = re.compile(r"licen[cs]e|notice|credits|copying|authors", re.I)
MACHINE = re.compile(r"IOPlatform(?:SerialNumber)|(?:ipify)\.org|(?:ifconfig)\.me|(?:icanhazip)\.com")
IN_URLS = {"git", "token", "tok", "gh_token"}
PNG_EXTRAS = {b"tEXt", b"zTXt", b"iTXt", b"eXIf", b"iCCP", b"tIME"}
JPEG_EXTRAS = {0xE1, 0xE2, 0xED, 0xFE}


def of_others(tree):
    file = tree / "REUSE.toml"
    entries = tomllib.loads(file.read_text())["annotations"] if file.is_file() else []
    return {path for entry in entries for path in ([entry["path"]] if isinstance(entry["path"], str) else entry["path"])}


def allowed(name, domain, ending):
    domain = domain.lower()
    return (name.lower() == "noreply" or domain == "users.noreply.github.com" or ending.lower() in NOT_A_DOMAIN
            or re.search(r"(^|\.)example\.(com|org|net)$", domain) or ending.lower() in ("example", "test", "invalid", "local")
            or domain == "github.com" and name.lower() in IN_URLS
            or re.match(r"\d{14}\.", name))


def picture_extras(data):
    if data.startswith(b"\x89PNG"):
        at = 8
        while at + 8 <= len(data):
            size, kind = struct.unpack(">I4s", data[at:at + 8])
            if kind in PNG_EXTRAS:
                return True
            at += 12 + size
    elif data.startswith(b"\xff\xd8"):
        at = 2
        while at + 4 <= len(data) and data[at] == 0xFF and data[at + 1] != 0xDA:
            if data[at + 1] in JPEG_EXTRAS:
                return True
            at += 2 + struct.unpack(">H", data[at + 2:at + 4])[0]
    return False


def check(tree, tracked):
    others, problems = of_others(tree), []
    for path in tracked:
        file = tree / path
        if not file.is_file() or file.is_symlink():
            continue
        data = file.read_bytes()
        if picture_extras(data):
            problems.append("%s: the picture carries metadata or a screen's color profile" % path)
        if b"\0" in data[:8000]:
            continue
        may_name = path in others or CREDITS.search(path)
        for number, line in enumerate(data.decode(errors="replace").splitlines(), 1):
            if any(name.rstrip(".") not in NOBODY for name in HOME.findall(line)):
                problems.append("%s:%d: a home folder" % (path, number))
            if MACHINE.search(line):
                problems.append("%s:%d: what identifies a machine" % (path, number))
            if not may_name and any(not allowed(*found) for found in MAIL.findall(line)):
                problems.append("%s:%d: an email address" % (path, number))
    return problems


if __name__ == "__main__":
    tree = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".")
    tracked = subprocess.run(["git", "-C", str(tree), "ls-files", "-z"], capture_output=True, text=True, check=True).stdout.split("\0")
    problems = check(tree, [path for path in tracked if path])
    print("\n".join(problems) or "Nothing that names a person")
    sys.exit(bool(problems))
