#!/bin/bash
# prepare-guest.sh ROOT AGENT: as root on the host, make a never-booted system
# volume come up without Setup Assistant: user admin (password admin, logs in
# by itself), uvm-agent at boot, and a line on the console when launchd is up.
set -euo pipefail
root=$1 agent=$2
plb=/usr/libexec/PlistBuddy
mkdir -p "$root"/usr/local/bin "$root"/private/var/db "$root"/Library/LaunchDaemons "$root"/Users/admin "$root"/Volumes "$root"/dev
[ -e "$root/etc" ] || ln -s private/etc "$root/etc"; [ -e "$root/var" ] || ln -s private/var "$root/var"; [ -e "$root/tmp" ] || ln -s private/tmp "$root/tmp"
mkdir -p "$root"/private/{etc,tmp,var/{log,run,tmp,vm,root}}; chmod 1777 "$root/private/tmp" "$root/private/var/tmp"
touch "$root/private/var/db/.AppleSetupDone"; chown -R 501:20 "$root/Users/admin"
install -o root -g wheel -m 755 "$agent" "$root/usr/local/bin/uvm-agent"
cat > "$root/usr/local/bin/uvm-booted" <<'P'
#!/bin/sh
echo "UVM-RC-STARTED $(/usr/bin/sw_vers | /usr/bin/tr '\n' ' ') $(/usr/bin/uname -v)" > /dev/console
while :; do echo "UVM-RC-ALIVE $(/usr/bin/who | /usr/bin/tr '\n' ' ')" > /dev/console; /bin/sleep 5; done
P
chmod 755 "$root/usr/local/bin/uvm-booted"
for j in agent booted; do
  f=$root/Library/LaunchDaemons/dev.uvm.$j.plist; rm -f "$f"
  $plb -c "Add :Label string dev.uvm.$j" -c "Add :ProgramArguments array" -c "Add :ProgramArguments:0 string /usr/local/bin/uvm-$j" \
    -c "Add :RunAtLoad bool true" -c "Add :KeepAlive bool true" "$f" > /dev/null
  chown root:wheel "$f"; chmod 644 "$f"
done
if [ -n "${DIAG:-}" ]; then
  cat > "$root/private/etc/rc.installer_cleanup" <<'P'
#!/bin/sh
(for t in 60 90; do sleep $t; echo "UVM-DIAG $t"; ps axo pid,ppid,stat,wchan,command; ioreg -l -w0 | grep -E "busy [1-9]|IOPlatformUUID"; kextstat | cut -c1-90 | grep -i "smc\|steal\|8254\|ACPI"; tail -40 /var/log/system.log; done > /dev/console 2>&1) &
P
  chmod 755 "$root/private/etc/rc.installer_cleanup"
fi
here=$(cd "$(dirname "$0")" && pwd)
ds=$root/private/var/db/dslocal/nodes/Default
t=$root/System/Library/DirectoryServices/DefaultLocalDB/Default
if [ ! -f "$ds/groups/admin.plist" ] && [ -d "$t" ]; then mkdir -p "$ds"; ditto "$t" "$ds"; chmod 700 "$root/private/var/db/dslocal" "$root/private/var/db/dslocal/nodes" "$ds"; fi
if [ -f "$ds/groups/admin.plist" ]; then python3 "$here/adduser.py" "$ds" admin admin; else echo "no user database"; find "$root" -path "*dslocal*" -maxdepth 7 -o -path "*DefaultLocalDB*" -maxdepth 7 | head; fi
$plb -c "Add :autoLoginUser string admin" "$root/Library/Preferences/com.apple.loginwindow.plist" > /dev/null
python3 -c 'k=[0x7D,0x89,0x52,0x23,0xD2,0xBC,0xDD,0xEA,0xA3,0xB9,0x1F]; import sys
b=b"admin\0"; b+=b"\0"*(-len(b)%12); sys.stdout.buffer.write(bytes(c^k[i%11] for i,c in enumerate(b)))' > "$root/private/etc/kcpassword"
chmod 600 "$root/private/etc/kcpassword"
