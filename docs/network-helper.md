# Decision: a root helper for the VM's network, not sudo and not setuid

Status: proposed, not built (24 December 2026). The uvm tool thread builds it when the tool needs it; until then `uvm-start` and `direct-boot.sh` run the VMM through `sudo` when `NET=1`.

## Why something has to run as root

Only one part of a start needs root: vmnet (`vmnet_start_interface`) refuses an unprivileged process unless it carries Apple's restricted `com.apple.vm.networking` entitlement, which needs Apple's approval for a provisioning profile. Everything else (Hypervisor.framework with `com.apple.security.hypervisor`, the disks, vsock, the serial port) works as the user.

## Options

| Option | Cost per start | Why not, or why |
|---|---|---|
| `sudo` around the VMM (today) | about 50 ms on GitHub's Macs (one more process), plus a password where sudo isn't open | The whole VMM, devices and guest included, runs as root |
| setuid-root launcher or VMM | none | Rejected: a setuid binary anyone can run, with a large attack surface |
| `com.apple.vm.networking` entitlement | none | Needs Apple's approval; keep as the long-term way if Apple grants it |
| **Helper installed by the PKG, started on demand by launchd** | one XPC round trip, about 1 ms | Chosen: root only for what needs it, and only while it's needed |

## What the helper does

1. **Installed by the PKG** as a LaunchDaemon (`/Library/LaunchDaemons/<id>.plist`) with a Mach service name; launchd starts it on the first request and lets it exit when idle. Nothing stays running between starts.
2. **Checks who asks**: the caller's audit token gives its uid and code signature. Only a client signed by the same team (the owner's Developer ID) is served, and only for a uid that is a member of an allowed group (by default `admin`; configurable in the PKG). Requests from anything else are refused and logged.
3. **Opens the network**: it calls `vmnet_start_interface` for the requested mode (shared, with the MAC address the client asks for) and keeps the interface alive for the VM's lifetime.
4. **Leaves the VMM to the user**: the helper never runs guest code and never builds a VMM command line. It returns one end of a socketpair that carries the vmnet interface's packets; `uvm-start` starts `uvm-vmm-core` as the asking user with that descriptor (`-s 6,virtio-net,fd=N`), so root ends before the guest runs.
   - If a packet relay costs too much: the helper starts the VMM itself and drops to the caller's uid and groups (`setgid`, `initgroups`, `setuid`) after opening vmnet and before `exec`, with vmnet's descriptors inherited. That needs vmnet to keep working after the drop, which has to be tested.
5. **Ends with the VM**: when the VMM exits (process watched with a dispatch source), it stops the interface and exits when idle.
6. **Logs** each request with uid, client signature, VM folder and result, through `os_log`.

## Interface (draft)

`start(vmdir, mac, mode) -> fd` over XPC, then the client starts the VMM itself with the fd (`-s 6,virtio-net,fd=N`), so the helper never builds a VMM command line from what the client sends. This keeps the helper a few hundred lines: it validates two strings and a mode, opens vmnet, relays packets, and ends.

## Open

- Packet relay cost per packet against today's in-process vmnet (measure on a physical Mac, then in GitHub's Macs).
- Whether GitHub's runners allow a LaunchDaemon to be installed by our PKG (they allow `sudo`, so yes in principle).
