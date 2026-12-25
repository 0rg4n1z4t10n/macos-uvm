## Docker-like commands and published ports

Everything in 0.0.6, plus a command line that works the way `docker` does, published ports and
`uvm start`/`uvm restart`.

**Images built before this release run as before, but `-p` needs a new build.** Each image keeps the base it was built on, along with that base's guest agent, and an older agent can't connect to a port in the guest. Build those images again before using `-p` with them.

### New

- **Docker-style flags:**
  - `uvm run -d IMAGE -- COMMAND` runs the command in the background. Its output goes to the instance's `output.log`.
  - `uvm logs -f` follows the output and `uvm logs -n N` shows the last N lines.
  - `-w`, `-i` and `--env-file` work on `run` and `exec`, and `exec -d` runs a command in the background.
  - `ps -q` and `images -q` print only names, `stop -t SECONDS` sets the wait, and `rmi -f` ignores a missing image.
  - `uvm kill` powers an instance off, and `uvm wait` waits for it to stop and prints its exit status. What the guest
    had already synced to a disk is still there after `uvm kill`, and the disk checks clean; only unsynced writes are lost.
  - `uvm ps -a` shows how each command ended.
- **`uvm start` and `uvm restart`:** a stopped instance starts again in the background from its own disk. An
  instance created with a command runs that command again, with the same user, environment and working
  directory. On images on the macOS recovery base, `/Volumes/uvmwork` starts empty at every start.
  `restart` stops a running instance first.
- **`uvm cp` copies folders** both ways and follows docker's rules: `SRC/.` copies what is inside the folder, and
  a folder that already exists at the destination gets the copy inside it. A folder copied out to `-` is
  written as a tar archive.
- **Published ports, `-p`:** `uvm run -p 8080:80 IMAGE` makes the guest's TCP port 80 reachable at
  **127.0.0.1:8080** on this Mac. Unlike docker, the port is only on this Mac's own address by default; write
  `-p 0.0.0.0:8080:80` to open it on every network interface. `-p 80` picks a free port, and `uvm port NAME`
  and `uvm ps` show which one. The VM needs no network card and no `sudo` for this. Only TCP is supported. A
  port that another program already holds stops the start and names the port (`port-taken: cannot publish port
  127.0.0.1:8080: ...`). `ports:` in `uvm.yaml` publishes ports for every `uvm run` of the image on the Mac
  that built it, and a `-p` for the same guest port takes precedence. Ports are never pushed to a registry.
  `uvm start` publishes the instance's ports again.
- **A start waits up to 10 seconds for a disk image that macOS hasn't released yet**, then names the disk if
  it is still in use.
- `uvm start --code-signing-checks` turns the kernel's code signing checks back on for that start, as
  `uvm run --code-signing-checks` does.

### Not yet: shared folders on Intel

Images on the macOS recovery base (Intel) don't support `-v` yet. `uvm run -v` stops before any VM starts:

    uvm: usage: -v isn't available yet for images on the macOS recovery base; copy files in with `uvm cp`

`uvm build` also refuses `volumes:` in a `uvm.yaml` that builds `from: recovery`. Use a `copy:` step, or
`uvm cp` while the VM runs. The read-only folder disks of earlier releases (`-v DIR:TAG:ro`) are gone,
replaced by live folders that are coming soon. On Apple silicon, `-v HOST_DIR:GUEST_DIR[:ro]` shares a live
folder that the guest can write to, unless `:ro` is given.

### Updating

- **The base is made again** on the first build or run after updating, because the guest programs and the
  tool that writes the base changed. This happens once and takes about 2 minutes longer (BUILD_FIGURE).

### Tested

- **Tested on Linux only so far:** the docker-style flags, `start`/`restart`, `cp` of folders, the wait for a
  busy disk, the `-v` and `volumes:` refusals, and `-p` from the command line to the guest. For `-p`, uvm-start
  was replaced by a stand-in that runs the guest's agent on Linux.
- **The VMM's side of the ports** (`uvm-vmm -p`, `PORTS` in `uvm-start`, exit 15 for a taken port, the agent's
  `connect`) is tested on Linux: its unit tests, and a Linux guest under KVM in the VMM's own CI.
- **The VMM thread's other fixes since 0.0.6** (AHCI writes, vsock, network bursts, the serial console, older
  kernels) come with this release.
- **On an Intel Mac** (GitHub's macos-15-intel, the installed PKG, the full round trip with push and pull): on top
  of 0.0.6's checks, `-p` from this Mac to a TCP server in the guest, `uvm port` and `uvm ps` showing it, a second
  instance on the same port stopping with `port-taken` and leaving nothing running, the port answering again after
  `uvm restart` and after `uvm stop` and `uvm start`, the command of an instance running again at each start with
  its output added to `uvm logs`, `uvm cp` of folders in and out (`SRC/.`, into an existing folder, out to `-` as
  tar), and the `-v` and `volumes:` refusals (RESULT).

### Needs

As in 0.0.6: an Intel Mac with macOS 15 and a Recovery volume, and `sudo` once to make the base.

### Licence

macos-uvm is now licensed under the Apache License 2.0. The PKG also installs the notices that the licences of its
third-party parts ask for, and a release stops if one is missing.

### Known limits

- uvm starts one VM at a time on an Intel Mac; a second `uvm run` or `uvm start` while one runs stops at once with
  `vm-running`.
