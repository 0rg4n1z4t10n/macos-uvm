#now
# xpcroleaccountd's staging folder: how macOS has it, how the VM has it; then the same in the VM, while the test still tries.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
f=/private/var/db/com.apple.xpc.roleaccountd.staging
sudo ls -lde /private/var/db $f; sudo stat -f '%u:%g %Lp %Sf' $f; sudo xattr -l $f; strings -a /usr/libexec/xpcroleaccountd | grep -iE 'staging|var/db|%o' | head
own=$(sudo stat -f '%u:%g' $f) mode=$(sudo stat -f '%Lp' $f)
g -t 60 "ls -lden /private/var/db $f /com.apple.xpc.roleaccountd.staging /private/var; mkdir -p $f; chown ${own:-0:0} $f; chmod ${mode:-755} $f; ls -lden $f; tail -4 /uvm/work/uitest.log | cut -c1-200"
for i in $(seq 14); do sleep 20; g -t 30 "grep -aE 'roleaccountd|arbiter' /var/log/system.log | tail -3 | cut -c1-260; ps axo pid,stat,etime,command | grep -iE 'dtarbiter|ProbeUITests|/Probe' | grep -v grep | cut -c1-190; grep -aE 'Test [CcSs]|\*\*' /uvm/work/uitest.log | tail -3"; echo "-- $((i * 20)) s"; done
