#!/bin/bash
# Drive uvm-vmm the way the uvm CLI does: a bundle (config.json + raw disk),
# `uvm-vmm run --bundle --control`, then STATUS, timing, and KILL over the
# control socket. Firmware and OpenCore come from an installed-layout libexec
# dir, as the PKG will lay them out. Needs FW, OSXKVM and a built vmm/hv.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
OUT=${OUT:-$PWD/out-vmm}; mkdir -p "$OUT"; cd "$OUT"
SECS=${SECS:-120}
"$here/get-basesystem.sh"

lib=$PWD/libexec; rm -rf "$lib"; mkdir -p "$lib/firmware"
cp "$here/../hv/build/uvm-vmm" "$here/../hv/build/uvm-vmm-core" "$lib/"
cp "$FW/BHYVE.fd" "$lib/firmware/BHYVE.fd"
# opencore.img as the PKG will ship it: memory sizes are placeholders that
# uvm-vmm overwrites in a clone of the image at start.
python3 "$here/mkopencore.py" "$OSXKVM/OpenCore" oc-template --memory-template --boot-args "serial=3" --log "" >/dev/null
rm -f oc-template.cdr; hdiutil create -quiet -fs MS-DOS -volname OPENCORE -size 64m -layout GPTSPUD \
  -format UDTO -srcfolder oc-template oc-template && mv oc-template.cdr "$lib/opencore.img"
grep -c "<integer>999999</integer>" "$lib/opencore.img" | sed 's/^/memory placeholders in opencore.img: /'

b=$PWD/bundle; rm -rf "$b"; mkdir -p "$b"
cp -c BaseSystem.cdr "$b/disk.img" 2>/dev/null || cp BaseSystem.cdr "$b/disk.img"
cat > "$b/config.json" <<JSON
{"arch": "amd64", "cpuCount": 4, "memorySize": 4294967296, "display": {"width": 1280, "height": 800}}
JSON
sock=$PWD/ctl.sock; rm -f "$sock"
ctl() { python3 - "$sock" "$1" <<'PY'
import socket, sys
s = socket.socket(socket.AF_UNIX); s.settimeout(3)
try:
    s.connect(sys.argv[1]); s.sendall((sys.argv[2] + "\n").encode()); print(s.recv(200).decode().strip())
except Exception as e:
    print("ERR", e)
PY
}
echo "== uvm-vmm run (backend interface), 4 vCPUs, 4G"
t0=$(python3 -c 'import time; print(time.time())')
export UVM_T0=$t0
"$lib/uvm-vmm" run --bundle "$b" --control "$sock" 2> backend.err | python3 "$here/ts.py" serial-backend.log &
pid=$!
started=""
for i in $(seq "$SECS"); do
  sleep 1
  if [ -z "$started" ] && [ "$(ctl STATUS)" = running ]; then
    started=$(python3 -c "import time; print(round(time.time()-$t0, 2))"); echo "STATUS running after ${started} s"
  fi
  kill -0 $pid 2>/dev/null || { echo "uvm-vmm exited at ${i}s"; break; }
done
ls -la ~/Library/Caches/macos-uvm/ 2>/dev/null
echo "PAUSE: $(ctl PAUSE)"; sleep 2; echo "RESUME: $(ctl RESUME)"
echo "AGENT: $(ctl AGENT)"
echo "KILL: $(ctl KILL)"
for i in $(seq 30); do kill -0 $pid 2>/dev/null || break; sleep 1; done
wait $pid; echo "uvm-vmm exit status $?"
python3 "$here/milestones.py" serial-backend.log
echo "-- stderr"; grep -v "vmx_set_ctlreg\|uvm-vmm: \(vcpu\|ahci\|ioapic\)\|fbuf:" backend.err | head -20
