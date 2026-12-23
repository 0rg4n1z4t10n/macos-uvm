# uvm-vmm (Intel): our VMM on Hypervisor.framework

Starting point: [hyperkit](https://github.com/moby/hyperkit) at commit
3cb0d5475244761c61e6fd4a562702c26b46f846 (itself xhyve, a port of FreeBSD's bhyve
to Hypervisor.framework). BSD licensed; see `LICENSE.hyperkit` and each file's
header. Removed: the OCaml qcow backend, vpnkit networking and virtio-9p.

Goal: boot x86_64 macOS (≤ macOS 26) through UEFI + OpenCore as fast as the guest
allows, with the uvm backend interface on top (`uvm-vmm run --bundle --control`).
What macOS needs beyond what hyperkit has is tracked in `../README.md`.
