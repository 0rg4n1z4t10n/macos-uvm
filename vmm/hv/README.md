# uvm-vmm (Intel): our VMM on Hypervisor.framework

Starting point: [hyperkit](https://github.com/moby/hyperkit) at commit
3cb0d5475244761c61e6fd4a562702c26b46f846 (itself xhyve, a port of FreeBSD's bhyve
to Hypervisor.framework). BSD licensed; see `LICENSE.hyperkit` and each file's
header. Removed: the OCaml qcow backend, vpnkit networking and virtio-9p.

Goal: boot x86_64 macOS (≤ macOS 26) through UEFI + OpenCore as fast as the guest
allows, with the uvm backend interface on top (`uvm-vmm run --bundle --control`).
What macOS needs beyond what hyperkit has is tracked in `../README.md`.

## Publishing ports (`-p`)

    uvm-vmm-core ... -s 7,virtio-sock,guest_cid=3,path=DIR -p 8080:80 -p 0.0.0.0:2222:22/tcp -p [::1]:0:80 ...

`-p [IP:]HOSTPORT:GUESTPORT[/tcp]` publishes a TCP port of the guest on the host, like `docker run -p`. It needs neither a
network card nor root: `src/lib/publish.c` listens on the host and passes each connection through the virtio-sock device to
our agent, which connects to 127.0.0.1 in the guest, or to ::1 if that is refused (`connect` in
[`docs/spec/agent-protocol.md`](../../docs/spec/agent-protocol.md)).

- Without an address it is 127.0.0.1, so only this machine reaches it. Docker's default is every interface: `0.0.0.0:8080:80`.
  An IPv6 address needs brackets, and `[::]` doesn't include IPv4. Names, port ranges and UDP aren't supported.
- HOSTPORT 0 takes any free port. Each one is reported on stderr before the VM is made: `uvm-vmm: port 127.0.0.1:49152 -> 80`.
- A port that can't be had ends the VMM before that, with `uvm-vmm: cannot publish port 127.0.0.1:8080: it is taken` (or the
  system's reason) and exit code 69. A wrong option, or no virtio-sock device, gives 64.
- Under 1024, macOS lets programs that aren't root listen on `0.0.0.0` and `[::]` only.
- Clients may come while the guest still starts. They wait for the agent, up to two minutes. After that a port where nothing
  listens resets the connection, as docker's does. Each direction ends by itself.
- 800 connections at a time; more wait until one ends. Servers in the guest see 127.0.0.1 as the client's address.

A VM without `-p` has nothing of this, no thread either. `tests/test_publish.c` tests it against a made-up guest,
`../kvm/linuxguest.sh` with a real one.

## Profiling a guest

`UVM_VMM_PROF=FILE` samples every running vCPU each `UVM_VMM_PROF_US` microseconds
(default 1000): guest RIP, stack and the exit that followed, plus what the VMM
spent on each kind of exit, port and device address every 100 ms. The guest is
unchanged and off means one test per VM entry and exit. FILE is written as the VM
runs, so a killed VM loses at most the last 100 ms. `../tools/kprof.py` reads it
and finds function names in a Kernel Debug Kit; its header describes the format.
`src/lib/uvm_prof.c` explains how ticks are attributed.
