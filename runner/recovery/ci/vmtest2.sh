# vmtest2.sh: run in the VM as root over the agent, with the layer at /Volumes/actions-runner, on the
# fast-boot base (our process 1, Apple's launchd only on demand). Steps of PLAN.md's test.
L=/Volumes/actions-runner
for i in $(seq 30); do [ -e $L/runner-env.sh ] && break; sleep 1; done
echo "-- layer after $i s: $(cat /private/var/run/uvm-disks.txt 2>/dev/null | tr '\n' ' ')"
. $L/runner-env.sh; cd $L/actions-runner
t() { local s=$(date +%s); "$@"; local rc=$?; echo "   [rc=$rc, $(( $(date +%s) - s )) s]"; }
reg() { perl -e 'alarm shift; exec @ARGV' 90 ./config.sh --unattended --url https://github.com/0rg4n1z4t10n/macos-uvm --token AAAAAAAAAAAAAAAAAAAAAAAAAAAAA --name probe --ephemeral 2>&1 | grep -v "^$" | tail -6; }
echo "-- 1. without launchd ($(ps -o comm= -p 1))"
n=$(ls externals/node*/bin/node | head -1)
t $n -e 'fetch("https://api.github.com/zen").then(r => r.text()).then(t => console.log(process.version, "fetch:", t))'
t git clone -q --depth 1 https://github.com/actions/hello-world-javascript-action.git $L/tmp/hello && git -C $L/tmp/hello log --oneline -1
t ./bin/Runner.Listener --version
dev() { cp $L/devid/node $L/tmp/node$1; perl -e 'alarm shift; exec @ARGV' ${2:-30} $L/tmp/node$1 -e 'console.log("Developer ID node runs", process.version)' 2>&1 | tail -1; echo "   [rc=${PIPESTATUS[0]}]"; rm -f $L/tmp/node$1; }
echo "-- Developer ID signed node, without launchd"; t dev 1
echo "-- 2. registration with a made-up token, still without launchd"; t reg
echo "-- 3. Apple's services from the layer's jobs file"; t $L/services.sh
echo "-- 4. registration with a made-up token, with them"; t reg
for j in securityd opendirectoryd configd cfprefsd.xpc.daemon; do
  reg 2>&1 | grep -qi "not found\|invalid\|401\|404\|unauthorized\|token" && break
  echo "-- 5. adding $j"; echo "$j" >> $L/jobs; $L/services.sh | tail -2; t reg
done
echo "-- 7. Developer ID signed node with trustd and notifyd only"; t dev 2
echo "-- 8. amfid (MobileFileIntegrity) added"; s=$(date +%s); echo MobileFileIntegrity >> $L/jobs; $L/services.sh | tail -2; echo "   amfid job loaded in $(( $(date +%s) - s )) s"
t dev 3 60
for j in logd configd securityd opendirectoryd; do
  dev 4 20 | grep -q "runs" && break
  echo "-- 9. amfid still refuses: adding $j"; echo "$j" >> $L/jobs; $L/services.sh | tail -1; t dev 5 60
done
echo "-- amfid's start, from the kernel's view"; launchctl print system/com.apple.MobileFileIntegrity 2>/dev/null | grep -E "state|pid|runs|last exit" | head -5
echo "-- 10. uvm-run.sh with a config that isn't a real one"
mkdir -p /private/var/run/uvm-runner; printf 'bm90IGEgcmVhbCBjb25maWc=' > /private/var/run/uvm-runner/jitconfig
t perl -e 'alarm shift; exec @ARGV' 60 $L/uvm-run.sh 2>&1 | tail -6
[ -e /private/var/run/uvm-runner/jitconfig ] && echo "config left behind" || echo "config gone"
echo "-- launchd jobs now"; launchctl list 2>/dev/null | awk 'NR > 1 {print $3}' | grep -v "^com.github" | tr '\n' ' '; echo
rm -rf $L/tmp/hello; echo "vmtest2 done"
