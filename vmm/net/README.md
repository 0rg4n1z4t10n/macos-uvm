# A network for VMs without root

uvm-vmm gives a VM a network card on gvproxy (containers/gvisor-tap-vsock, Apache-2.0), a switch that runs as the user:
`-s 6,virtio-tap,unixgram=SOCKET` (`vmm/hv/src/lib/net_unixgram.c`) sends one Ethernet frame per datagram to gvproxy's
`-listen-vfkit unixgram://SOCKET`. gvproxy answers DHCP and DNS and makes the VM's connections from the Mac's own
sockets, so neither it nor the VMM needs root, unlike vmnet.

## What a VM reaches

A VM may run other people's code, such as a CI job, so by default it reaches the internet and nothing else. gvproxy as
uvm builds it (`gvproxy/build.sh`: the pinned release's source, `gvproxy/uvm_filter.go` added, `gvproxy/forwarders.patch`
applied) refuses every TCP connection, UDP datagram and ping whose final address, after gvproxy's own translation, is:

- loopback (127.0.0.0/8, ::1), private (10/8, 172.16/12, 192.168/16, fc00::/7), link-local (169.254/16, fe80::/10),
  carrier NAT (100.64.0.0/10), multicast and broadcast (224.0.0.0/4, 240.0.0.0/4, ff00::/8), unspecified and the
  other unrouted blocks in `uvm_filter.go`, including the IPv6 forms that carry an IPv4 address;
- any of the Mac's own addresses, public ones too.

The check is on the address, not the name, so a public name that points at a private address is refused as well.
`UVM_NET_LOCAL=1` in gvproxy's environment lifts it. It is a setting of whoever starts the VM, never of an image,
since an image can come from someone else.

Two more defaults of gvproxy that uvm changes in its configuration: 192.168.127.254 (host.containers.internal) leads to
the Mac's 127.0.0.1, and the guest can ask gvproxy at 192.168.127.1:80 to open ports on the Mac
(`/services/forwarder/expose`). uvm gives gvproxy no such translation and a token that the VM never sees, so neither
works.

gvproxy itself still asks the Mac's DNS servers on the VM's behalf, which may be on the local network.

The Apple silicon boot test (`arm64-boot-test/guest/gvproxy.sh` on its branch) uses gvproxy's release binary, which has
none of this: whatever takes gvproxy there into a product should build it with `gvproxy/build.sh` instead.

## Tests

`test/run.sh`, on Linux or a Mac: gvproxy answers DHCP through the VMM's own socket code, and TCP and UDP from the VM
reach none of the machine's own addresses nor 127.0.0.1, unless `UVM_NET_LOCAL=1`. `go test` in the forwarder package
(run by `build.sh`) covers every refused block and some public addresses.
