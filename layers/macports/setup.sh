#!/bin/bash
# MacPorts and all its packages are made for /opt/local, and it takes no ready-made packages when that is a link. /opt is on the VM's volume in
# memory; where uvm-init can make the system disk writable, it moves there, and the VM gets a copy of MacPorts of its own.
set -euo pipefail
state=${UVM_STATE:-/Volumes/uvmwork}/macports
[ -e /opt/local/bin/port ] && exit
if /usr/local/uvm/uvm-init writable /usr/local 2> /dev/null && { [ ! -L /opt ] || rm /opt 2> /dev/null; } && mkdir -p /opt/local; then
  cp -R /Volumes/macports/local/. /opt/local/
else
  mkdir -p "$state" /opt
  cp -R /Volumes/macports/local "$state/"
  ln -sfn "$state/local" /opt/local
fi
