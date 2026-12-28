#!/usr/bin/env python3
"""How a file lies on its disk, on macOS: extents.py FILE..."""
import fcntl, os, struct, sys

F_LOG2PHYS_EXT = 65
for path in sys.argv[1:]:
    with open(path, "rb") as f:
        size, at, runs = os.fstat(f.fileno()).st_size, 0, []
        while at < size:
            _, length, start = struct.unpack("=Iqq", fcntl.fcntl(f, F_LOG2PHYS_EXT, struct.pack("=Iqq", 0, size - at, at)))
            if runs and runs[-1][1] + runs[-1][2] == start:
                runs[-1][2] += length
            else:
                runs.append([at, start, length])
            at += length
    print("%s: %d extents, %.1f MB; first %s" % (path, len(runs), size / 1e6, [(a, l) for a, _, l in runs[:6]]))
