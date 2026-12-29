#!/bin/bash
# quick-login.sh NAME PASSWORD          in the VM, as root: a login without two waits
# quick-login.sh --undo NAME PASSWORD   both as Apple has them again
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin:/usr/libexec
right=system.login.console kept=/private/var/db/uvm-login
edit() { PlistBuddy -c "$2" "$1"; }
record() { echo "/private/var/db/dslocal/nodes/Default/users/$1.plist"; }
# The directory service writes its own copy of the record back when it's ended, so it stands still during the change and is ended hard. launchd starts it again.
change() { # NAME PASSWORD FILE: the user's password record becomes FILE
    killall -STOP opendirectoryd
    edit "$(record "$1")" "Import :ShadowHashData:0 $3" || true
    killall -KILL opendirectoryd
    for i in 1 2 3 4 5 6 7 8 9 10; do dscl . -authonly "$1" "$2" 2> /dev/null && return; sleep 0.5; done
    return 1
}
if [ "$1" = --undo ]; then
    [ ! -f "$kept.rule" ] || { security authorizationdb write "$right" < "$kept.rule" && rm "$kept.rule"; }
    [ ! -f "$kept.$2" ] || { change "$2" "$3" "$kept.$2" && rm "$kept.$2"; }
    exit
fi
work=$(mktemp -d /private/tmp/uvm-login.XXXXXX)
trap 'rm -rf "$work"' EXIT
hash=$work/hash.plist

# The password's hash with one round. The password of a throwaway VM protects nothing, and the login checks it up to five times.
dscl . -authonly "$1" "$2"
edit "$(record "$1")" 'Print :ShadowHashData:0' | perl -0777 -pe 's/\n\z//' > "$hash"
[ -f "$kept.$1" ] || (umask 077; cp "$hash" "$kept.$1")
UVM_PASSWORD=$2 perl -MDigest::SHA=hmac_sha512 -e '
    open my $r, "<", "/dev/urandom"; read $r, my $salt, 32;
    open my $s, ">", "$ARGV[0]/salt"; print $s $salt;
    open my $e, ">", "$ARGV[0]/entropy"; print $e map { hmac_sha512($salt . pack("N", $_), $ENV{UVM_PASSWORD}) } 1, 2' "$work"
edit "$hash" 'Set :SALTED-SHA512-PBKDF2:iterations 1'
edit "$hash" "Import :SALTED-SHA512-PBKDF2:salt $work/salt"
edit "$hash" "Import :SALTED-SHA512-PBKDF2:entropy $work/entropy"
plutil -convert binary1 "$hash"
change "$1" "$2" "$hash" || { change "$1" "$2" "$kept.$1"; echo "the quick hash wasn't accepted, Apple's is back" >&2; exit 1; }

# The login's step for Macs that a company manages. Without a profile it has nothing to do.
security authorizationdb read "$right" > "$work/rule" 2> /dev/null
n=0
while step=$(edit "$work/rule" "Print :mechanisms:$n" 2> /dev/null); do
    if [ "$step" = MCXMechanism:login ]; then
        [ -f "$kept.rule" ] || cp "$work/rule" "$kept.rule"
        edit "$work/rule" "Delete :mechanisms:$n"
        security authorizationdb write "$right" < "$work/rule"
        break
    fi
    n=$((n + 1))
done
