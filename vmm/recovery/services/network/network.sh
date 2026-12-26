#!/bin/bash
# Tells configd about the network that our net service set up, so that mDNSResponder and Apple's libraries know of it too. Runs again when it changes.
set -u
lease=${LEASE:-/var/run/uvm-lease.txt}
until [ -s "$lease" ]; do sleep 0.05; done
of() { awk -v name="$1" '$1 == name {printf "%s%s", sep, $2; sep = " "}' "$lease"; }
launchctl bootout system/com.github.uvm.dns 2> /dev/null && first=1
scutil <<S
d.init
d.add Addresses * $(of address)
d.add SubnetMasks * $(of mask)
d.add Router $(of router)
d.add InterfaceName $(of interface)
set State:/Network/Service/uvm/IPv4
d.init
d.add ServerAddresses * $(of dns)
set State:/Network/Service/uvm/DNS
S
[ -z "${first:-}" ] || launchctl kickstart -k system/com.apple.mDNSResponder.reloaded
