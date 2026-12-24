#!/usr/bin/env python3
"""Where the time of the first command goes: firststeps.py VMDIR [TIMEOUT]. In place of uvmctl.py wait-ready: waits for
the guest's agent, then times single requests to it, one after the other, each on a connection of its own."""
import json, sys, time
import uvmctl

vmdir = sys.argv[1]
listener = uvmctl.ReadyListener(vmdir)
connected, at, line = next(iter(listener.events(float(sys.argv[2]) if len(sys.argv) > 2 else 100)))
out = [("line after connection", at - connected)]
ep = uvmctl.VsockEndpoint(vmdir)


def timed(name, step):
    t = time.time()
    step()
    out.append((name, time.time() - t))


for n in (1, 2, 3):
    timed("ping %d" % n, lambda: uvmctl.ping(ep))
for argv in (["/usr/bin/true"], ["/usr/bin/true"], ["/bin/sh", "-c", "true"], ["/bin/sh", "-c", "true"], ["/bin/sh", "-c", "/usr/bin/true"]):
    timed(" ".join(argv), lambda: uvmctl.run(ep, argv, timeout=60))
listener.close()
print(line.strip())
print(" | ".join("%s %.1f" % (name, 1000 * t) for name, t in out))
