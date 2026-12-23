#!/bin/bash
# share.sh PATH...: export folders read-only over NFS to this Mac and to VMs on
# vmnet's network. Paths on the data volume are given by their real path.
set -euo pipefail
: | sudo tee /etc/exports > /dev/null
for p in "$@"; do
  printf '%s -ro -maproot=root -alldirs localhost\n%s -ro -maproot=root -alldirs -network 192.168.0.0 -mask 255.255.0.0\n' "$p" "$p" | sudo tee -a /etc/exports
done
sudo nfsd enable; sudo nfsd start 2> /dev/null || true; sleep 1; sudo nfsd update; sleep 2; showmount -e localhost
