#!/usr/bin/env python3
"""others.py [STATE]: one line on the processor time that GitHub's own programs and macOS's disk services take on this Mac, so that slow
measurements can be told apart. It only looks. Root sees all of them (sudo -n). Percent of one processor, since the last call with the same
STATE file, or since the program's start for a new one. A program's children that have ended count for it: ankaupd.sh does its work in them,
and so, at launchd, does every service that has ended, ankaupd.sh too: launchd starts it anew each time."""
import ctypes, json, os, subprocess, sys, time

# What the line calls it, and what its command contains.
WATCHED = [("ankaupd", "/Anka/addons/ankaupd"), ("anka", "/Anka/addons/"), ("provjobd", "/provjobd"), ("agent", "/hosted-compute-agent"),
           ("diskarbitrationd", "/diskarbitrationd"), ("storagekitd", "/storagekitd"), ("mds", "/mds"), ("mds", "/mdworker"), ("trustd", "/trustd"),
           ("fseventsd", "/fseventsd"), ("launchd and ended", "/sbin/launchd")]
JOB = "/Runner.Worker"


def usage():
    """A function that gives a process's seconds of processor time with those of its ended children, or None."""
    libc, base = ctypes.CDLL(None), (ctypes.c_uint32 * 2)()
    libc.mach_timebase_info(base)

    def seconds(pid):
        # struct rusage_info_v1: a UUID of 16 bytes and 16 numbers, user and system time first, those of the children 11th and 12th.
        info = (ctypes.c_uint64 * 32)()
        if libc.proc_pid_rusage(pid, 1, info) != 0:
            return None
        return (info[2] + info[3] + info[12] + info[13]) * base[0] / base[1] / 1e9
    return seconds


def elapsed(text):
    days, _, clock = text.rpartition("-")
    total = 0
    for part in clock.split(":"):
        total = total * 60 + int(part)
    return total + 86400 * int(days or 0)


def families(listing):
    """{name: [(pid, seconds since its start)]}, with the processes that a watched one started and that still run."""
    parent, name, age, jobs = {}, {}, {}, set()
    for line in listing.splitlines():
        pid, above, since, command = line.split(None, 3)
        pid = int(pid)
        parent[pid], age[pid] = int(above), elapsed(since)
        if JOB in command:
            jobs.add(pid)
        name[pid] = next((n for n, part in WATCHED if part in command), None)
    found = {}
    for pid in parent:
        up = pid
        # A session's own scripts run under Runner.Worker, so its children aren't counted.
        while name.get(up) is None and up not in jobs and parent.get(up, 0) > 1:
            up = parent[up]
        if name.get(up) and up not in jobs:
            found.setdefault(name[up], []).append((pid, age[pid]))
    return found


def report(found, seconds, before, now):
    """The line's parts and the next state."""
    parts, state = [], {"at": now}
    for name in dict.fromkeys(n for n, _ in WATCHED):
        if name not in found:
            continue
        used_all, oldest = 0.0, max(age for _, age in found[name])
        for pid, _ in found[name]:
            used = seconds(pid)
            if used is None:
                continue
            state[str(pid)] = used
            used_all += max(0.0, used - before.get(str(pid), 0.0))
        span = min(now - before["at"], max(oldest, 1)) if before else max(oldest, 1)
        parts.append("%s %.0f%% (%d s old)" % (name, 100 * used_all / max(span, 0.1), oldest))
    return parts, state


def main():
    path, before = sys.argv[1] if len(sys.argv) > 1 else None, {}
    if path and os.path.exists(path):
        with open(path) as f:
            before = json.load(f)
    listing = subprocess.run(["ps", "-axo", "pid=,ppid=,etime=,command="], capture_output=True, text=True, errors="replace").stdout
    parts, state = report(families(listing), usage(), before, time.time())
    if path:
        with open(path, "w") as f:
            json.dump(state, f)
    print("OTHERS %s %s" % (time.strftime("%H:%M:%S", time.gmtime()), ", ".join(parts) or "none of them runs"))


if __name__ == "__main__":
    main()
