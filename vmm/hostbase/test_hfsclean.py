#!/usr/bin/env python3
"""Tests hostfs clean on Linux: test_hfsclean.py HOSTFS. Linux writes to a volume of hostfs and to one of
Debian's mkfs.hfsplus (Apple's newfs_hfs), and deletes: afterwards no deleted name or content is in the disk, everything else is as before,
and Apple's fsck_hfs agrees. Without the right to mount, only what needs no mount is tested."""
import hashlib, json, os, shutil, struct, subprocess, sys, tempfile
from test_hostfs import PART, Volume, fsck

GONE = "Deleted-by-a-step"


def clean(hostfs, disk):
    r = subprocess.run([hostfs, "clean", disk], capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr


def mounted(volume, script, *args):
    mnt = tempfile.mkdtemp()
    mount = ["sudo", "-n", "mount", "-t", "hfsplus", "-o", "loop,force", volume, mnt]
    try:
        if sys.platform != "linux" or subprocess.run(mount, capture_output=True).returncode:
            return None
        try:
            return subprocess.check_output(["sudo", "-n", "sh", "-ec", "export LC_ALL=C; cd \"$1\"; shift; " + script, "sh", mnt, *args], text=True)
        finally:
            subprocess.check_call(["sudo", "-n", "umount", mnt])
    finally:
        os.rmdir(mnt)


SUMS = "find . -type f -not -name '.journal*' -print0 | sort -z | xargs -0 md5sum; find . | sort | md5sum"
WRITE = """mkdir -p keep gone; for i in $(seq 3000); do echo "$1 secret $i" > "gone/$1 $i"; echo "kept $i" > "keep/file $i"; done
  dd if=/dev/urandom of=keep/big bs=1M count=6 status=none; for i in $(seq 40); do yes "$1 content" | head -c 300000 > "gone/$1 big $i"; sync; dd if=/dev/zero of="keep/gap $i" bs=5000 count=1 status=none; sync; done
  rm gone/*[02468]; sync; for i in $(seq 9); do for f in 1 2 3; do yes "more $i" | head -c 90000 >> "keep/in pieces $f"; sync; done; done
  yes "$1 tail" | head -c 4000 > keep/shorter; sync; truncate -s 10 keep/shorter; rm -r gone; sync"""


def spoiled(hostfs, work, disk, at, bytes_, why):
    with open(disk, "rb") as f:
        data = bytearray(f.read())
    data[at:at + len(bytes_)] = bytes_
    with open(work + "/spoiled", "wb") as f:
        f.write(data)
    status, said = clean(hostfs, work + "/spoiled")
    assert status == 3 and why in said, (status, said)
    assert open(work + "/spoiled", "rb").read() == data


def main(hostfs):
    work = tempfile.mkdtemp()
    os.makedirs(work + "/src/work")
    open(work + "/src/uvm-session", "w").close()
    with open(work + "/src/uvm-layer.json", "w") as f:
        f.write('{"name": "layer"}')
    with open(work + "/spec", "w") as f:
        f.write("volume\tuvmdata\nowner\troot\njournal\nroom\t64\ntree\t%s\t/\tall\n" % (work + "/src"))
    said = json.loads(subprocess.check_output([hostfs, "image", work + "/spec", work + "/disk"]))
    assert os.stat(work + "/disk").st_blocks * 512 < 2 << 20
    data = open(work + "/disk", "rb").read()
    volume = Volume(data)
    files = {path: (mode, len(d or b"")) for path, mode, d in volume.tree()}
    assert set(files) == {"/work", "/uvm-session", "/uvm-layer.json", "/.journal", "/.journal_info_block"}, files
    at = struct.unpack_from(">Q", volume.v, struct.unpack_from(">I", volume.v, 1024 + 12)[0] * 4096 + 36)[0]
    fsck(work + "/volume", volume.v)
    status, out = clean(hostfs, work + "/disk")
    assert status == 0 and json.loads(out) == {"free": 64 << 20, "zeroed": 0}, out
    assert open(work + "/disk", "rb").read() == data
    header = PART + 1024
    spoiled(hostfs, work, work + "/disk", header + 4, b"\0\0\x20\0", "cleanly")
    spoiled(hostfs, work, work + "/disk", PART + at + 16, struct.pack("<Q", 1024), "journal isn't empty")
    spoiled(hostfs, work, work + "/disk", header + 48, b"\0\0\0\1", "count of free blocks")
    spoiled(hostfs, work, work + "/disk", header, b"BD", "no HFS+")
    print("hostfs: a disk with a journal, %d bytes; clean changes nothing on it, and refuses four that aren't in order" % said["disk"])

    done = []
    with open(work + "/spec", "a") as f:
        f.write("room\t200\n")
    subprocess.check_call([hostfs, "image", work + "/spec", work + "/disk"], stdout=subprocess.DEVNULL)
    with open(work + "/ours", "wb") as f:
        f.write(Volume(open(work + "/disk", "rb").read()).v)
    kinds = ["ours"]
    if shutil.which("mkfs.hfsplus"):
        for kind, options in (("theirs", ["-J"]), ("theirs-1k", ["-b", "1024", "-n", "c=4096"])):
            with open(work + "/" + kind, "wb") as f:
                f.truncate(200 << 20)
            subprocess.check_call(["mkfs.hfsplus", "-v", "theirs", *options, work + "/" + kind], stdout=subprocess.DEVNULL)
            kinds.append(kind)
    for kind in kinds:
        path = work + "/" + kind
        before = mounted(path, WRITE + "\n" + SUMS, GONE)
        if before is None:
            break
        dirty = open(path, "rb").read()
        assert GONE.encode() in dirty and GONE.encode("utf-16-be") in dirty
        if kind == "ours":
            with open(work + "/disk", "r+b") as f:
                f.seek(PART)
                f.write(dirty)
            path = work + "/disk"
        status, out = clean(hostfs, path)
        assert status == 0 and json.loads(out)["zeroed"] > 10 << 20, (kind, out)
        after = open(path, "rb").read()
        assert GONE.encode() not in after and GONE.encode("utf-16-be") not in after, kind
        v = after[PART:len(after) - PART] if kind == "ours" else after
        fsck(work + "/after", v)
        assert mounted(work + "/after", SUMS) == before, kind
        assert clean(hostfs, path)[1].endswith('"zeroed": 0}\n')
        done.append(kind)
    print("hostfs clean: " + (", ".join(done) + ": nothing deleted is left, the files are as before" if done else "no right to mount here"))
    shutil.rmtree(work)


if __name__ == "__main__":
    main(os.path.abspath(sys.argv[1]))
