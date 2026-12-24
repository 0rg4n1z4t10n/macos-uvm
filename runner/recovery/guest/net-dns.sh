#!/bin/bash
# net-dns.sh [SERVER...]: give macOS a DNS server when DHCP left it none, as
# Recovery does in uvm-vmm. Default: the vmnet gateway, then public resolvers.
set -u
[ $# -gt 0 ] || set -- "$(netstat -rn -f inet | awk '$1 == "default" {print $2; exit}')" 1.1.1.1 8.8.8.8
svc=$(echo 'list State:/Network/Service/[^/]+/IPv4' | scutil | sed -n 's|.*State:/Network/Service/\([^/]*\)/IPv4.*|\1|p' | head -1)
[ -n "$svc" ] || { echo "net-dns: no network service with an address" >&2; exit 1; }
scutil <<S
d.init
d.add ServerAddresses * $*
set State:/Network/Service/$svc/DNS
S
echo "net-dns: $* for service $svc"
