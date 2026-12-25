"""frames.py CI-DIR VMDIR REMOTE LOCAL: fetches a file as `uvmctl get` does and
says which parts of LOCAL arrive, to see where a transfer loses data."""

import sys

sys.path.insert(0, sys.argv[1])
import uvmctl


def main(vmdir, remote, local):
    with open(local, "rb") as f:
        data = f.read()
    got = bytearray()
    done = uvmctl.operate(uvmctl.VsockEndpoint(vmdir), uvmctl.request("get", path=remote), stdout=got.extend, timeout=60)
    print("answer %s, status %s, %d of %d bytes" % (done.response, done.status, len(got), len(data)))
    at = 0
    while at < len(got):
        there = data.find(got[at:at + 32])
        if there < 0:
            print("%d: not in the file: %s" % (at, bytes(got[at:at + 32]).hex()))
            break
        n = 0
        while at + n + 4096 <= len(got) and got[at + n:at + n + 4096] == data[there + n:there + n + 4096]:
            n += 4096
        while at + n < len(got) and there + n < len(data) and got[at + n] == data[there + n]:
            n += 1
        print("%d: %d bytes from %d on" % (at, n, there))
        at += n


main(*sys.argv[2:5])
