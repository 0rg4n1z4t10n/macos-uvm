# launchd on demand from a process 1 boot: plain hand-over, the userspace-reboot variable, and with recovery's own services there.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS=System/Library/dyld NETKEY=$KEY KCBOOT=1
hand() {
  local tag=$1; shift
  image $tag JOB=agent "$@"
  sudo rm -f vm/vsock/00000002.*
  python3 "$B/uvmctl.py" --vsock vm wait-ready --timeout 60 > vm/ready2.json 2>&1 & w=$!
  sleep 1; python3 -c 'import time; print(time.time())' > vm/t1
  uc exec --timeout 10 -- /bin/kill -USR1 1
  wait $w; cat vm/ready2.json; python3 -c 'import json; t=float(open("vm/t1").read()); r=json.loads(open("vm/ready2.json").readline()); print("== '$tag': agent back under launchd %.2f s after the signal" % (r["host_time"]-t))' 2>/dev/null || tail -c 2500 vm/serial.log
  uc --wait 10 exec --timeout 20 -- /bin/sh -c 'ps -p 1 -o comm=; launchctl list | wc -l; ps ax | wc -l; mount | head'
  cp vm/serial.log log/serial-$tag.log
  grep -a -E "boot-task|Skipping|ondemand|Early boot|exec" vm/serial.log | cut -c1-170 | tail -25
}
hand handover-trim TRIM=1 DISABLE=.
hand handover-env TRIM=1 DISABLE=. BOOT_ARGS="serial=3 uvm.reboot-env=1"
hand handover-services TRIM=1
sleep 20; uc exec --timeout 60 -- /bin/sh -c 'launchctl list | wc -l; launchctl list | head -60; /usr/local/uvm/lookup github.com | head -4; curl -sS -m 15 -o /dev/null -w "%{http_code} dns %{time_namelookup}\n" https://github.com; scutil --dns | head -12'
