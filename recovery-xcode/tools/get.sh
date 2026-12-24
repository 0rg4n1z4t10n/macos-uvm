#!/bin/bash
# get.sh GUEST_FILE LOCAL_FILE: copy a small file out of the VM over its serial
# shell. Kernel messages can cut into a line, so each line carries its number
# and a sum, and damaged ones are asked for again.
exec python3 - "$1" "$2" <<'P'
import os, re, subprocess, sys
src, dst = sys.argv[1:]
sh = lambda c: subprocess.run([os.environ["VMM"] + "/ci/vmsh.py", "-t", "90", c], capture_output=True, text=True, errors="replace").stdout
perl = """perl -0777 -ne '@w = split / /, "%s"; $n = int((length($_) + 99) / 100); print "SIZE $n\\n"; for $i (@w ? @w : 0..$n-1) { $c = substr($_, $i * 100, 100); print "L $i ", unpack("H*", $c), " ", unpack("%%32C*", $c), "\\n" }' '%s'"""
got, n = {}, None
for attempt in range(8):
    want = "" if n is None else " ".join(str(i) for i in range(n) if i not in got)
    if n is not None and not want: break
    out = sh(perl % (want, src))
    m = re.search(r"SIZE (\d+)", out); n = int(m[1]) if m else n
    for i, h, s in re.findall(r"^L (\d+) ([0-9a-f]+) (\d+)$", out, re.M):
        if len(h) % 2 == 0 and sum(bytes.fromhex(h)) == int(s): got[int(i)] = bytes.fromhex(h)
open(dst, "wb").write(b"".join(got[i] for i in sorted(got)))
print(dst, "complete" if n and len(got) == n else "%s of %s lines" % (len(got), n), os.path.getsize(dst), "bytes")
P
