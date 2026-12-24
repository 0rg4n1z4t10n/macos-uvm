# vmm/guest/: the first process and base services of the macOS guest

One small C program, `uvm-init`, installed as `/sbin/launchd` of the recovery-based image
(`PID1=uvm` for `vmm/recovery/mkrecovery.sh`; Apple's launchd stays as `/sbin/launchd.apple`).
It uses libSystem only, so it needs none of Apple's services.

| Part | What it does | Why the base can't do without it |
|---|---|---|
| process 1 (`init.c`) | RAM volumes for Data and /Volumes, starts and restarts the services below, reaps orphans, halts | the kernel panics without a process 1; the system volume is read-only |
| `agent` | runs commands for the host over vsock: separate stdin, stdout and stderr, terminals with resize, signals, exit codes, files in and out | the only way in |
| `net` | asks the kernel to name the network card (configd's job otherwise), DHCP, default route, resolv.conf | macOS doesn't create en0 by itself |
| `dns` | answers name lookups on mDNSResponder's socket, from /etc/hosts and the DHCP server's DNS | libSystem's getaddrinfo asks only that socket |
| `disks` | mounts extra disks (layers) under /Volumes by name, then ends | diskarbitrationd does it 105 s after the shell |

Everything else (launchd, configd, mDNSResponder, diskarbitrationd, trustd, amfid, ...) is for
layers that need it: `kill -USR1 1` hands process 1 over to Apple's launchd, and the agent's open
connections survive that.

Boot arguments: `uvm.net=0`, `uvm.disks=0`, `uvm.shell=1` (serial shell), `uvm.hostname=NAME`,
`uvm.data=MB` (limit of the RAM Data volume), `uvm.etc=copy`, `uvm.reboot-env=1`. Marks in
nanoseconds of kernel uptime are in `/var/run/uvm-init.txt`, mounted layers in
`/var/run/uvm-disks.txt`.

Naming the network card takes an entitlement that macOS accepts only from Apple's own
programs while its code signing checks are on. `net` therefore starts configd with
`uvm-ifname.dylib` loaded, which makes that one kernel call and ends the process before
configd's own code runs. This needs SIP off in the guest, which the image has anyway.

Host side: `vmm/ci/uvmctl.py` (`exec`, `put`, `get`, `ping`, `wait-ready`, `proxy`). With
`--ready PORT` the agent connects to the host as soon as it runs, so nothing has to poll.

Build: `make` on macOS, `make CROSS=1 build/uvm-init-x86_64` elsewhere (ziglang from PyPI).
Tests on Linux: `test_net.py`, `test_dns.py`, and `make build/agent-linux && ./test_agent.py
"build/agent-linux agent"`.
