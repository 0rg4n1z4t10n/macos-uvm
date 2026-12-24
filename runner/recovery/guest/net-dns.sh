#!/bin/bash
# net-dns.sh [SERVER...]: give the VM a DNS server when DHCP left it none, as
# Recovery does in uvm-vmm (default: the gateway, then public resolvers). It
# goes to configd for mDNSResponder and to /etc/resolv.conf for the base's own
# resolver. Only if names still don't resolve are the GitHub addresses from
# the layer's hosts file (resolved when the layer was built) put in /etc/hosts.
set -u
L=$(cd "$(dirname "$0")" && pwd)
gw=$(netstat -rn -f inet | awk '$1 == "default" {print $2; exit}')
[ $# -gt 0 ] || set -- $gw 1.1.1.1 8.8.8.8
ip=$(ifconfig en0 2>/dev/null | awk '/inet / {print $2; exit}')
svc=$(echo 'list State:/Network/Service/[^/]+/IPv4' | scutil | sed -n 's|.*State:/Network/Service/\([^/]*\)/IPv4.*|\1|p' | head -1)
if [ -z "$svc" ] && [ -n "$ip" ]; then
  # No network service at all: publish one for en0, as IPConfiguration would.
  svc=uvm
  scutil <<S
d.init
d.add Addresses * $ip
d.add InterfaceName en0
d.add Router $gw
set State:/Network/Service/$svc/IPv4
S
fi
if [ -n "$svc" ]; then
  scutil <<S
d.init
d.add ServerAddresses * $*
set State:/Network/Service/$svc/DNS
S
  echo "net-dns: $* for service $svc"
fi
{ echo "# uvm-runner"; for a in "$@"; do echo "nameserver $a"; done; } > /etc/resolv.conf 2>/dev/null
for i in 1 2 3 4 5; do
  [ -n "$(curl -s -m 5 -o /dev/null -w '%{remote_ip}' https://api.github.com/ 2>/dev/null)" ] && { echo "net-dns: names resolve"; exit 0; }
  sleep 1
done
echo "net-dns: names still don't resolve"
if [ -s "$L/hosts" ] && ! grep -q "uvm-runner" /etc/hosts 2>/dev/null; then
  { echo "# uvm-runner: GitHub addresses"; cat "$L/hosts"; } >> /etc/hosts && echo "net-dns: $(wc -l < "$L/hosts" | tr -d ' ') GitHub addresses in /etc/hosts"
fi
