#!/usr/bin/env python3
"""signatures.py VERSION LIBRARY COMPAT CHECK: runs CHECK (old/check_signature.c) on the kernels of a macOS from 11.0.1 to 12.2.1, on Linux. The first three arguments are card.py's. Prints counts only."""
import os, subprocess, sys
check = sys.argv.pop()
sys.argv.append("/tmp")
import card

_, vol = card.volume(card.version)
got = []
for kernel in "kernel.release.t8020", "kernel.release.vmapple":
    to = "/tmp/%s-%s" % (card.version, kernel)
    if card.c.volume_copy(vol, ("/System/Library/Kernels/" + kernel).encode(), to.encode()) > 0 and os.path.getsize(to):
        got.append(to)
assert got
sys.exit(subprocess.run([check, *got]).returncode)
