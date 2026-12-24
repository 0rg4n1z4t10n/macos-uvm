# 002: boot Recovery in uvm-vmm with the layer disk and check the runner
# offline: it starts, node and git run, the clock, the network as far as it goes.
cd "$OUT"
sudo defaults write /Library/Preferences/SystemConfiguration/com.apple.vmnet Shared_Net_Address 192.168.77.1
sudo defaults write /Library/Preferences/SystemConfiguration/com.apple.vmnet Shared_Net_Mask 255.255.255.0
mkdir -p vm; cp -c data.cdr vm/data.cdr
NET=1 CPUS=4 MEM=6G "$VMM/ci/vm-up.sh" || { tail -40 vm/serial.log | cut -c1-200; exit 1; }
vmsh=$VMM/ci/vmsh.py
echo "host clock: $(date -u +%FT%TZ)"
$vmsh 'echo "guest clock: $(date -u +%FT%TZ)"; sw_vers; ls /Volumes; df -h /Volumes/uvmdata | tail -1'
$vmsh -t 600 - <<'S'
. /Volumes/uvmdata/runner-env.sh; cd /Volumes/uvmdata/actions-runner
echo "-- Runner.Listener --version"; ./bin/Runner.Listener --version; echo "rc=$?"
for n in externals/node*/bin/node; do echo "-- $n"; $n -e 'console.log(process.version, process.arch)'; echo "rc=$?"; done
echo "-- git"; git --version; git init -q /Volumes/uvmdata/tmp/gt && echo "git init ok"
echo "-- network"; ifconfig -a | grep -E "^[a-z]|inet " ; netstat -rn -f inet | head -8
scutil --dns 2>&1 | head -12
echo "-- processes"; ps -axo pid,command | grep -E "mDNSResponder|trustd|configd|securityd|opendirectoryd|notifyd" | grep -v grep
echo "-- reach GitHub by address (no name lookup)"
curl -sS -m 15 -o /dev/null -w "github.com by IP: %{http_code}\n" --resolve github.com:443:140.82.112.3 https://github.com/ 2>&1
echo "-- name lookup"; dscacheutil -q host -a name api.github.com 2>&1 | head -4
curl -sS -m 15 -o /dev/null -w "api.github.com: %{http_code}\n" https://api.github.com/zen 2>&1
echo "-- runner registration with a bogus token (shows how far .NET networking gets)"
timeout() { perl -e 'alarm shift; exec @ARGV' "$@"; }
timeout 120 ./config.sh --unattended --url https://github.com/0rg4n1z4t10n/macos-uvm --token AAAAAAAAAAAAAAAAAAAAAAAAAAAAA --name probe --ephemeral 2>&1 | tail -12
echo "rc=$?"
S
"$VMM/ci/vm-down.sh"
echo "002 done"
