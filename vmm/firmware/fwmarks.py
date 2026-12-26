#!/usr/bin/env python3
"""Turn the VMM's boot timeline into a table.

Usage: fwmarks.py VMM_LOG [EDK2_TREE...]

Reads lines like "uvm-time: 123.456 mark DXES 0" (stderr of uvm-vmm, or of the
QEMU in test/qemu) and prints each mark with the time since the one before.
BHYVE-uvm-prof.fd marks every driver: DRVS and DRVE around its entry point,
with the first 32 bits of the driver's file GUID. Those become one line per
driver: "load" is the time since the mark before it (finding, copying and
relocating the image) and "run" the time in its entry point, without the
images started inside it. Names come from the .inf files in the edk2 tree
(default: EDK2 or WORKSPACE) and in UvmPkg next to this script.
"""
import os, re, sys

MARKS = {"SECS": "first code in SEC", "PEIS": "memory and clock known", "DXES": "DXE core starts",
         "DXEE": "all drivers dispatched", "BDSS": "boot device selection", "LDOS": "loading the boot loader",
         "XBSS": "ExitBootServices starts", "XBSE": "ExitBootServices ends"}

def names(roots):
    out = {}
    for root in roots:
        for d, dirs, files in os.walk(root):
            dirs[:] = [x for x in dirs if x not in ("Build", ".git", "Conf", "BaseTools")]
            for f in files:
                if not f.endswith(".inf"):
                    continue
                s = open(os.path.join(d, f), errors="replace").read()
                g = re.search(r"^\s*FILE_GUID\s*=\s*([0-9A-Fa-f]{8})-", s, re.M)
                b = re.search(r"^\s*BASE_NAME\s*=\s*(\S+)", s, re.M)
                t = re.search(r"^\s*MODULE_TYPE\s*=\s*(\S+)", s, re.M)
                if g and b and t and t.group(1) != "BASE" and not re.search(r"^\s*LIBRARY_CLASS\s*=", s, re.M):
                    out.setdefault(int(g.group(1), 16), b.group(1))
    return out

def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    here = os.path.dirname(os.path.abspath(__file__))
    roots = sys.argv[2:] or [r for r in (os.environ.get("EDK2"), os.environ.get("WORKSPACE")) if r]
    known = names([os.path.join(here, "UvmPkg")] + roots)
    marks = [(float(t), tag, int(v, 16)) for t, tag, v in
             re.findall(r"uvm-time: ([0-9.]+) mark (\S{4}) ([0-9a-fA-Fx]+)", open(sys.argv[1], errors="replace").read())]
    if not marks:
        sys.exit("no marks in " + sys.argv[1])
    last, stack, drivers = marks[0][0], [], []
    print("%10s %9s %9s  %s" % ("at ms", "load", "run", "what"))
    for t, tag, v in marks:
        if tag == "DRVS":
            stack.append([v, t, 0.0, t - last])
        elif tag == "DRVE" and stack:
            v, start, inner, load = stack.pop()
            total = t - start
            if stack:
                stack[-1][2] += total + load
            name = known.get(v, "%08x" % v) if v else "(not from the firmware)"
            drivers.append((load + total - inner, name))
            print("%10.3f %9.3f %9.3f  %s%s" % (start, load, total - inner, "  " * len(stack), name))
        else:
            print("%10.3f %9.3f %9s  -- %s %s%s" % (t, t - last, "", tag, MARKS.get(tag, ""), " (%x)" % v if v else ""))
        last = t
    if drivers:
        print("\nslowest (load + run):")
        for d, n in sorted(drivers, reverse=True)[:12]:
            print("%10.3f  %s" % (d, n))

if __name__ == "__main__":
    main()
