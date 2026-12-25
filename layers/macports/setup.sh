#!/bin/bash
# MacPorts and all its packages are made for /opt/local. The VM gets a copy of its own there, on the work disk.
set -euo pipefail
state=${UVM_STATE:-/Volumes/uvmwork}/macports
[ -e /opt/local/bin/port ] && exit
mkdir -p "$state" /opt
cp -R /Volumes/macports/local "$state/"
ln -sfn "$state/local" /opt/local
