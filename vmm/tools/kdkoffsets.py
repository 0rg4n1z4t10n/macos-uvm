#!/usr/bin/env python3
"""Print, as JSON, the struct offsets kthreads.py needs, read from a KDK
kernel's dSYM with lldb's Python module.
Usage: PYTHONPATH=$(lldb -P) xcrun python3 kdkoffsets.py KDK_KERNEL"""
import json, sys
import lldb

dbg = lldb.SBDebugger.Create()
target = dbg.CreateTarget(sys.argv[1])


def find(name, field):
    types = target.FindTypes(name)
    for i in range(types.GetSize()):
        t = types.GetTypeAtIndex(i).GetCanonicalType()
        hit = member(t, field)
        if hit is not None:
            return t, hit
    return None, None


def member(t, field, base=0):
    for i in range(t.GetNumberOfFields()):
        f = t.GetFieldAtIndex(i)
        if f.GetName() == field:
            return base + f.GetOffsetInBytes()
        if not f.GetName():
            hit = member(f.GetType().GetCanonicalType(), field, base + f.GetOffsetInBytes())
            if hit is not None:
                return hit
    return None


out = {}
for tname, fields in (("thread", ("threads", "state", "wait_event", "continuation", "kernel_stack")),
                      ("pmap", ("pm_cr3",))):
    for f in fields:
        _, o = find(tname, f)
        out["%s.%s" % (tname, f)] = o
t, _ = find("thread_kernel_state", "machine")
out["sizeof.thread_kernel_state"] = t.GetByteSize() if t else None
print(json.dumps(out))
