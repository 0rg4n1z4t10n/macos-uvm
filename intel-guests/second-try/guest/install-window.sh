#!/bin/sh
# Runs in the recovery, from the first MB of the disk that run.sh's window_base makes. Apple's launchd stays the first program and gets one job more, our agent.
# The third part names jobs of Apple's that launchd then doesn't get, one a line, up to the line end.
part() { /bin/dd if=/s of="$2" bs=1048576 skip="$1" count=1 2> /dev/null && /bin/chmod 755 "$2"; }
trap 'echo UVM-BASE failed; /sbin/reboot -q' EXIT
set -ex
/bin/mkdir -p /usr/local/uvm
part 1 /usr/local/uvm/uvm-init
part 2 /usr/local/uvm/uvm-hand
part 3 /usr/local/uvm/jobs
while read -r job; do
  [ "$job" = end ] && break
  /bin/mv "/System/Library/LaunchDaemons/$job.plist" /usr/local/uvm/
done < /usr/local/uvm/jobs
/bin/cat > /System/Library/LaunchDaemons/com.github.uvm.agent.plist << 'END'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>com.github.uvm.agent</string>
	<key>ProgramArguments</key>
	<array>
		<string>/usr/local/uvm/uvm-init</string>
		<string>agent</string>
		<string>--no-vsock</string>
		<string>--mux</string>
		<string>disk</string>
	</array>
	<key>StandardErrorPath</key>
	<string>/dev/console</string>
	<key>RunAtLoad</key>
	<true/>
</dict>
</plist>
END
/bin/chmod 644 /System/Library/LaunchDaemons/com.github.uvm.agent.plist
/bin/rm /s
/bin/sync
echo UVM-BASE made
trap - EXIT
/sbin/mount -ur / || true
/sbin/reboot -q
exit
