# uvm-agent protocol (v1)

Proposal from the research work. The VM tool owns the agent, and its code is the source of truth.

## Transport

- The guest agent (`/usr/local/libexec/uvm-agent`, LaunchDaemon `io.github.0rg4n1z4t10n.uvm.agent`, runs as root) listens on
  AF_VSOCK port **7070**.
- The host connects through `VZVirtioSocketDevice.connect(toPort: 7070)`. Each operation uses its own connection, so
  many execs and copies can run at once.
- No authentication on the wire: only the host can open vsock connections to the guest. The agent never listens on
  TCP.

## Framing

Every message is a frame: `u32 length (big-endian, covers type + payload) | u8 type | payload`.

| Type | Name | Direction | Payload |
|---|---|---|---|
| 1 | request | host → guest | JSON object `{ "op": …, … }`, first frame on a connection |
| 2 | response | guest → host | JSON object, `{ "ok": true, … }` or `{ "ok": false, "error": { "code", "message" } }` |
| 3 | stdin | host → guest | raw bytes; empty payload = EOF |
| 4 | stdout | guest → host | raw bytes |
| 5 | stderr | guest → host | raw bytes |
| 6 | exit | guest → host | JSON `{ "status": 0, "signal": null }` |
| 7 | control | host → guest | JSON `{ "signal": "TERM" }` or `{ "resize": { "cols": 120, "rows": 40 } }` |
| 8 | data | both | raw bytes for file transfer |

Frames larger than 1 MiB are split. Unknown frame types close the connection.

## Operations

| op | Request fields | Behaviour |
|---|---|---|
| `hello` | `version` | Returns agent version, OS version and build, uptime, `ready` (login session up, network up) |
| `exec` | `argv`, `env`, `cwd`, `user`, `tty`, `cols`, `rows` | Spawns the process (PTY if `tty`), streams stdio frames, ends with `exit` |
| `put` | `path`, `mode`, `owner`, `size` | Host sends `data` frames, then an empty one; agent writes atomically |
| `get` | `path` | Agent streams `data` frames, then an empty one |
| `connect` | `port`, `host` | Connects to a TCP port in the guest; the connection then carries its bytes, see below |
| `refresh` | `names`, `contents`, `top` or `at` | Makes macOS look again at files of a shared folder that changed on the host, see below |
| `mount` | `tag`, `path`, `readOnly` | Runs `mount_virtiofs tag path` |
| `env` | `set` | Persists default env for later execs |
| `time` | `unixNanos` | Sets the guest clock (after host sleep or long pauses) |
| `runner` | `jitConfig`, `user`, `runnerDir` | Writes the JIT config to a 0600 file, starts `run.sh --jitconfig` as `user`, returns at once; the runner's exit is reported on this connection as an `exit` frame. Optional: only needed for warm standby VMs, since v1 hands the config over through a read-only shared directory |
| `shutdown` | `reboot` | Clean shutdown or reboot |

## A TCP port of the guest (`connect`)

`{"op": "connect", "port": 80}` reaches a server in the guest without a network card. `host` is a numeric address of the
guest's (names aren't looked up); without it the agent tries 127.0.0.1 and, if that is refused, ::1. The answer is one
frame:

- response `{"connected": true}`. No frames follow: every further byte in either direction belongs to the TCP
  connection. The host may send the first ones right behind the request, without waiting for the answer.
- error, a text. It starts with `refused: ` if nothing listens on the port, with `failed: ` if the connection failed
  otherwise. Any other text is about the request, such as `unknown op connect` from an agent that lacks it. `ping` lists
  `connect` among its `features`.

Either side ends its direction by shutting down its sending side, and the other direction goes on. Closing the whole
connection before the server has ended its side resets the server's connection. If the server resets it, the host gets
an end, and what it still sends fails. Not available over the serial link (`agent --mux`).

## Changes on the host in a shared folder (`refresh`)

macOS never asks a virtio-fs again about a name it has looked up or contents it has read, so it keeps showing a file as it
was before the host changed, replaced or removed it. The request

    {"op": "refresh", "top": "12888215676", "names": ["a", "src/b.c"], "contents": ["log"]}

makes it forget. `names` are looked up again, and lead to new files with contents of their own. For `src/b.c` the agent looks for
`src/.uvm-forget:N:b.c`, after which the VMM calls `src/b.c` gone until it is looked up; macOS notices on the way to a `rename()`,
which then fails for want of a target. `contents` is for files that a program in the guest has open, which would keep the old
ones otherwise: `msync(MS_INVALIDATE)`. Paths are relative to the folder. `top` is the inode number of the folder itself, a decimal text, which
finds every place it is mounted at; `at` gives the place instead. The answer is a response `{"refreshed": 3}` with the number of
paths.

(`N` is another number each time, because macOS remembers that a name led nowhere.)

Before `exec` starts a command, the agent looks for the name `.uvm-settle:N` in each shared folder and then asks for its size
(`statfs`). The VMM answers that once every change of the host's until then has been passed on.

`uvm-vmm` sends this by itself when the host's file events tell of a change to something the guest knows. `ping` lists
`refresh` among its `features`.

## Readiness

`uvm` treats a VM as ready when `hello` returns `ready: true`. The agent reports ready once the console user's
session exists (auto-login) and the default route is up, because Xcode and Simulator jobs need a GUI session.

## Install

The agent ships inside the `uvm` PKG as a universal guest binary. `uvm build` copies it into new base images; Tart
imports get it installed in the first build step over SSH (Tart images use admin/admin by default).
