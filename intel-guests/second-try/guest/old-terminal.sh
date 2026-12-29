#!/bin/sh
# Runs in a recovery of 10.7 to 10.12, from the first MB of the disk that run.sh's old-terminal makes. Apple's /etc/rc.install calls /etc/rc.cdrom.postWS, if
# there is one, right after the window server's start and before its language window: ours is Terminal, and stays, so nothing of the installer starts.
trap 'echo UVM-BASE failed; /sbin/reboot -q' EXIT
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
set -ex
cat > /etc/rc.cdrom.postWS << 'END'
#!/bin/sh
echo UVM-WINDOWS can come > /dev/console
export __OSINSTALL_ENVIRONMENT=1 CI_DEFAULT_OPENCL_USAGE=0 HOME=/var/root
exec /Applications/Utilities/Terminal.app/Contents/MacOS/Terminal > /dev/console 2>&1
END
chmod 755 /etc/rc.cdrom.postWS
cat > /var/root/.bash_profile << 'END'
echo UVM-SHELL in Terminal > /dev/console
sw_vers; ls /
[ -e /var/tmp/uvm-end ] || { touch /var/tmp/uvm-end; (sleep 15; ps -axo pid,time,comm | sort -k2 -r | head -40; df -k; echo UVM-END; sync; reboot -q) > /dev/console 2>&1 & }
END
cp /var/root/.bash_profile /var/root/.profile
rm /s
sync
echo UVM-BASE made
trap - EXIT
mount -ur / || true
reboot -q
exit
