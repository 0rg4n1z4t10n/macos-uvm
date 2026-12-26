#!/usr/bin/env python3
"""starts.py: writes a line for each VM that starts on this Mac, whoever starts it: a look each second at the programs that are new. GitHub's Macs go silent
after some 15 to 20 VMs (docs/silent-macs.md), so a session counts them. A program that makes many VMs in one process, like hvstress, counts once."""
import ctypes, os, re, subprocess, sys, time

VM = re.compile(r"uvm-vmm-core[^/]*$|hvstress$|qemu-system-x86_64$|com\.apple\.Virtualization\.VirtualMachine$")
# A program is bash or sudo for a moment before it is itself, so new ones are looked at this many times.
LOOKS = 4


def mac():
    libc = ctypes.CDLL(None)

    def pids():
        room = (ctypes.c_int * 20000)()
        libc.proc_listallpids(room, ctypes.sizeof(room))
        return {pid for pid in room if pid > 0}

    def path(pid):
        text = ctypes.create_string_buffer(4096)
        if libc.proc_pidpath(pid, text, 4096) > 0:
            return os.fsdecode(text.value)
        return subprocess.run(["ps", "-o", "comm=", "-p", str(pid)], capture_output=True, text=True).stdout.strip()
    return pids, path


def linux():
    """For the tests, which run side by side: only the VMs of this session's folder."""
    own = os.environ.get("GITHUB_WORKSPACE", "")

    def pids():
        return {int(n) for n in os.listdir("/proc") if n.isdigit()}

    def path(pid):
        try:
            with open("/proc/%d/cmdline" % pid, "rb") as f:
                words = os.fsdecode(f.read()).split("\0")
        except OSError:
            return ""
        return next((w for w in words[:2] if VM.search(w) and w.startswith(own)), "")
    return pids, path


class Count:
    def __init__(self, pids, path):
        self.pids, self.path = pids, path
        self.looks = dict.fromkeys(pids(), 0)
        self.vms = 0

    def look(self):
        """The names of the VMs that are new since the last look."""
        now, found = self.pids(), []
        self.looks = {pid: self.looks.get(pid, LOOKS) for pid in now}
        for pid in sorted(pid for pid, left in self.looks.items() if left):
            name = self.path(pid)
            if VM.search(name):
                self.looks[pid] = 0
                self.vms += 1
                found.append(os.path.basename(name))
            else:
                self.looks[pid] -= 1
        return found


def main():
    count = Count(*(mac() if sys.platform == "darwin" else linux()))
    above = os.getppid()
    while os.getppid() == above:
        for name in count.look():
            print(count.vms, time.strftime("%H:%M:%S", time.gmtime()), name, flush=True)
        time.sleep(1)


if __name__ == "__main__":
    main()
