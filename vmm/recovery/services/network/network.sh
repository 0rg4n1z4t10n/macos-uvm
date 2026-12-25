#!/bin/bash
# Tells configd about the network that our net service set up, so that mDNSResponder and Apple's libraries know of it too.
set -u
until [ -s /var/run/uvm-net.txt ]; do sleep 0.05; done
if=$(route -n get default | awk '/interface:/ {print $2}') gw=$(route -n get default | awk '/gateway:/ {print $2}')
read -r ip hex < <(ifconfig "$if" | awk '$1 == "inet" {print $2, $4; exit}')
mask=$((hex >> 24 & 255)).$((hex >> 16 & 255)).$((hex >> 8 & 255)).$((hex & 255))
dns=$(awk '$1 == "nameserver" {print $2}' /etc/resolv.conf | tr '\n' ' ')
launchctl bootout system/com.github.uvm.dns 2> /dev/null
scutil <<S
d.init
d.add Addresses * $ip
d.add SubnetMasks * $mask
d.add Router $gw
d.add InterfaceName $if
set State:/Network/Service/uvm/IPv4
d.init
d.add ServerAddresses * $dns
set State:/Network/Service/uvm/DNS
S
launchctl kickstart -k system/com.apple.mDNSResponder.reloaded
