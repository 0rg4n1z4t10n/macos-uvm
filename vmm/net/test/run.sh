#!/bin/bash
# run.sh: on Linux or a Mac, the VMM's network socket (vmm/hv/src/lib/net_unixgram.c) with gvproxy as macos-uvm builds it:
# DHCP answers, and TCP and UDP from the VM reach none of this machine's own addresses, nor 127.0.0.1 through gvproxy's
# 192.168.127.254, unless UVM_NET_LOCAL=1. GVPROXY: a gvproxy built by ../gvproxy/build.sh (made here if unset).
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd) inc=$here/../../hv/src/include lib=$here/../../hv/src/lib
work=$(mktemp -d); trap 'kill $(jobs -p) 2> /dev/null; rm -rf "$work"' EXIT
fail=0
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fail=1; fi; }
gv=${GVPROXY:-$work/gvproxy}; [ -x "$gv" ] || "$here/../gvproxy/build.sh" "$gv" > /dev/null || exit 1
for t in dhcp frame; do cc -O2 -Wall -I"$inc" -o "$work/$t" "$here/$t.c" "$lib/net_unixgram.c" || exit 1; done
mine=$(python3 -c 'import socket; s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.connect(("192.0.2.1", 1)); print(s.getsockname()[0])')
port=$((20000 + RANDOM % 20000))
start() { rm -f "$work/gv.sock" "$work/gv.sock.vm"; : > "$work/got"; env "$@" "$gv" -listen-vfkit "unixgram://$work/gv.sock" -ssh-port -1 > "$work/gv.log" 2>&1 & gp=$!
  for _ in $(seq 50); do [ -S "$work/gv.sock" ] && return; sleep 0.1; done; }
python3 "$here/listen.py" "$port" "$work/got" & sleep 0.5
start
check "gvproxy answers DHCP through the VMM's socket" '"$work/dhcp" "$work/gv.sock" | grep -q "^offer 192.168.127."'
kill $gp 2> /dev/null; wait $gp 2> /dev/null
reach() { start "$@"; "$work/frame" "$work/gv.sock" "$port" "$mine" 192.168.127.254; sleep 1; kill $gp 2> /dev/null; wait $gp 2> /dev/null; }
reach
for p in tcp udp; do
  check "$p to this machine's own address $mine is refused" '! grep -q "^$p" "$work/got"'
done
reach UVM_NET_LOCAL=1
check "with UVM_NET_LOCAL=1, TCP reaches $mine" 'grep -qx "tcp $mine" "$work/got"'
check "with UVM_NET_LOCAL=1, UDP reaches $mine" 'grep -qx "udp $mine" "$work/got"'
check "with UVM_NET_LOCAL=1, TCP to 192.168.127.254 reaches 127.0.0.1" 'grep -qx "tcp 127.0.0.1" "$work/got"'

# uvm-start's own start of gvproxy (vmm/tools/net_switch.c), with its configuration: no way to 127.0.0.1 through
# 192.168.127.254 even with UVM_NET_LOCAL=1, and the token file only the user can read.
cc -O2 -Wall -o "$work/switch" "$here/switch.c" || exit 1
vm=$work/vm; mkdir -p "$vm"; : > "$work/got"
coproc SW { UVM_GVPROXY=$gv UVM_NET_LOCAL=1 "$work/switch" "$vm"; }
read -r -t 10 line <&"${SW[0]}"
check "uvm-start's start of gvproxy makes its socket" '[ "$line" = ready ] && [ -S "$vm/net.sock" ]'
check "gvproxy's token file is the user's alone" '[ "$(stat -c %a "$vm/net.token" 2> /dev/null || stat -f %Lp "$vm/net.token")" = 600 ]'
check "it answers DHCP" '"$work/dhcp" "$vm/net.sock" | grep -q "^offer 192.168.127."'
eval "exec ${SW[1]}>&-"; wait "$SW_PID" 2> /dev/null
coproc SW { UVM_GVPROXY=$gv UVM_NET_LOCAL=1 "$work/switch" "$vm"; }
read -r -t 10 line <&"${SW[0]}"
"$work/frame" "$vm/net.sock" "$port" 192.168.127.254; sleep 1
eval "exec ${SW[1]}>&-"; wait "$SW_PID" 2> /dev/null
check "with uvm-start's configuration, 192.168.127.254 leads nowhere, even with UVM_NET_LOCAL=1" '! grep -q "^tcp 127.0.0.1" "$work/got"'
exit $fail
