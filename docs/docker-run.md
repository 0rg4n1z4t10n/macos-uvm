# uvm beside docker

What someone who types docker commands expects, what `uvm` has, and what is missing, by how much it is missed. Checked
against the command line of `claude/uvm-docker-parity-nnsngh` (c37aa2d5, 25 December 2026) and docker's reference.

## Missing, the most missed first

| docker | uvm today | What it takes |
|---|---|---|
| `run -p [IP:]HOST:GUEST[/tcp]`, `docker port`, the PORTS column of `ps` | nothing; a server in the VM can be reached only over a network card, which needs root on Intel | The VMM has it: `-p`, or `PORTS` for `uvm-start` (below). uvm passes the option on and prints what was published |
| `run -v HOST_DIR:GUEST_DIR[:ro]` | Intel: a read-only copy made into a disk image when the VM starts, at `/Volumes/TAG`. Apple silicon: the live folder, at a fixed place | The VMM has live folders, to read and write: `virtio-fs`, or `SHARES` for `uvm-start` (below). uvm mounts them where the user says |
| `run IMAGE COMMAND` | the command needs `--` before it | everything after IMAGE belongs to the command |
| the image's own command and `--entrypoint` | none: without a command the VM just runs | `command:` and `workdir:`, `env:` in `uvm.yaml`, kept in the image's config |
| `run -m 8g`, `-h NAME`, `-e KEY`, `-l KEY=VALUE` | `--memory 8g` but not `-m`; no hostname, no value taken from the host with `-e KEY` (`--env-file` does it), no labels | the command line; the hostname through the agent before the first command |
| `stats`, `top` | nothing | the VMM's processor time and memory, and the agent for the guest's processes |
| `pause`, `unpause` | nothing | `uvm-vmm-core` stops and goes on at SIGUSR1 and SIGUSR2; what macOS makes of the gap is untested |
| `run --restart`, `--health-cmd` | nothing | uvm would have to stay as a service; the runner's host service does this for its own VMs |
| `attach`, `rename`, `logs --since`, `ps --filter` | nothing | the command line; `attach` needs the agent to keep a command's streams for a second reader |
| `run --network none`, `--read-only`, `--mount`, `--tmpfs` | nothing; Intel VMs have no network unless asked (`NET=1`), so `none` is their default | the command line |

`-P`, `--cap-add`, `--device`, `--gpus`, `--ipc` and the like have no meaning for a macOS VM.

## There, and the same

`run -d --name --rm -i -t -e --env-file -w -u --cpus`, `exec -d -i -t -e --env-file -w -u`, `cp` for files and folders with
docker's rules and `-` for a stream, `start`, `stop -t`, `restart`, `kill`, `wait`, `rm -f`, `ps -a -q` with exit codes,
`logs -f -n`, `images -q`, `pull`, `push`, `tag`, `rmi -f`, `inspect`, `login`, `logout`, `build -t`.

Two differences stay: a Mac runs two macOS VMs at a time at most (Apple's licence, enforced on Apple silicon), and a VM takes
seconds to start, not a tenth of one.

**uvm's side of `-p` and `-v` is written** (25 December 2026): branch `claude/uvm-ports-folders-nnsngh`, with `uvm port`, the PORTS
column and `ports:` and `volumes:` in uvm.yaml. It binds to 127.0.0.1 where docker binds to every interface. The sections below say what it builds on.

## Publishing a port

`uvm-vmm-core -p [IP:]HOSTPORT:GUESTPORT[/tcp]`, as often as needed; with `uvm-start`, `PORTS="8080:80 127.0.0.1:2222:22"`.
It works without a network card and without root, through the agent (`connect` in
[spec/agent-protocol.md](spec/agent-protocol.md)). How it behaves is in [../vmm/hv/README.md](../vmm/hv/README.md).

For the command line:

- docker publishes on every interface unless told otherwise; the VMM on 127.0.0.1 only. uvm has to choose, and pass
  `0.0.0.0:` if it follows docker.
- `-p 80` alone means "any free port of the host" to docker: pass `0:80`. The ports taken are on the VMM's stderr
  (`vmm.err`) before the VM starts, one line each: `uvm-vmm: port 127.0.0.1:49152 -> 80`.
- A port that is taken: exit code 69 from the VMM, 15 from `uvm-start`, and one line in `vmm.err`.
- Not there: ranges, UDP.
- Apple silicon: `vmm/hv/src/lib/publish.c` needs no VMM of ours, only a Unix socket that takes `CID.PORT` in
  hexadecimal and becomes the vsock connection, and an agent with `connect`.

## Sharing a folder

`uvm-vmm-core -s SLOT,virtio-fs,[ro,]tag=TAG,path=FOLDER`; with `uvm-start`, `SHARES` with one `TAG=FOLDER[:ro]` per line, seven at
most. In the guest `mount_virtiofs TAG FOLDER` puts it in its place; until the agent does that by itself, uvm runs
`mkdir -p FOLDER && /sbin/mount_virtiofs TAG FOLDER` through `exec` before the user's command. It replaces the disk image that
`-v` makes today, which takes time for each start and holds a copy.

For the command line:

- `-v HOST:GUEST[:ro]` is docker's form. `HOST_DIR:TAG` can stay for a second part without a slash.
- docker creates a missing host folder; the VMM refuses it.
- Files that the user owns on the host belong to root in the guest. For a command with `-u`, the options `uid=` and `gid=` of the
  device say whom they should belong to.
- Any path works as GUEST: `/usr/local/uvm/uvm-init writable GUEST` before the mount makes the folder, also in `/` and on a shared
  layer ([../vmm/guest/README.md](../vmm/guest/README.md)); in place of `mkdir -p`. The agent's features list `writable` then.
- `:ro` is the VMM's to enforce. `mount_virtiofs` goes without `-r` even then: macOS checks nothing again in a folder that it
  mounted read-only, and so keeps showing what the host has changed since.
- What the host changes shows in the next command that `exec` starts, for which the base image needs an agent with `refresh`.
  A command waits for it, some hundredths of a second after a few changes, 10 s at most after thousands.
