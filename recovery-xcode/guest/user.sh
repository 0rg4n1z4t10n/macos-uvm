#!/bin/bash
# In the VM, as root after setup.sh: user.sh [COMMAND]: run COMMAND as the user runner (501), who gets the work disk. In a Simulator that root
# runs, iOS's backboardd asks the process of the normal user for accessibility settings, which is itself: it waits for
# its own answer, and UI tests fail. uvm-adduser is the control channel's (vmm/recovery/services/accounts).
here=$(cd "$(dirname "$0")" && pwd) h=/Users/runner
if ! grep -q "^runner:" /etc/master.passwd; then
  bash "$here/uvm-adduser" runner 501 || exit
  mkdir -p $h/Library && ln -sfn /uvm/root/Library/Developer $h/Library/Developer
  chown -R 501:20 $h /uvm/ /private/var/tmp/com.apple.CoreSimulator.SimDevice.* 2> /dev/null
fi
as="launchctl asuser 501"; $as true 2> /dev/null || { [ -n "${1:-}" ] || $as true; as=; }
# su can't set up the account's credentials here
[ -z "${1:-}" ] || exec $as /usr/bin/env HOME=$h USER=runner LOGNAME=runner PATH="$PATH" /usr/bin/perl -e \
  '$( = 20; $) = "20 20"; ($<, $>) = (501, 501); $> == 501 && $< == 501 or die "still user $>\n"; chdir $ENV{HOME}; exec "/bin/bash", "-c", $ARGV[0]' "$1"
