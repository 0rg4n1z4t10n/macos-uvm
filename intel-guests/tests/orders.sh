#UVM-ORDERS what the VM does in a test, the first MB of a disk of its own: uvm-apps is in the second, its jobs in the third, the apps already tested in the fourth, the only ones to test in the fifth, more options in the sixth.
exec > /dev/console 2>&1 < /dev/null
echo; echo UVM-ORDERS answers; (sleep 1; echo; echo UVM-ORDERS answers) &
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
sw_vers | sed 's/^/UVM-SYSTEM /'
d=/dev/disk$1 t=/private/var/tmp/uvm-tests
mkdir -p $t; chmod 755 $t
dd if=$d of=$t/uvm-apps bs=1048576 skip=1 count=1 2> /dev/null; chmod 755 $t/uvm-apps
n=2; for f in jobs done only more; do dd if=$d bs=1048576 skip=$n count=1 2> /dev/null | tr -d '\000' > $t/$f; chmod 644 $t/$f; n=$((n + 1)); done
o="$(cat $t/more) -jobs $t/jobs -done $t/done"; [ ! -s $t/only ] || o="$o -only $t/only"
touch /private/var/tmp/uvm-end
(while sleep 3; do
  [ -e /private/var/tmp/uvm-frozen ] || continue
  rm -f /private/var/tmp/uvm-frozen; ps -axo pid,stat,time,command | sort -k3 | tail -12 | cut -c1-120 | sed 's/^/UVM-SAMPLE /'
  for p in $(ps -axc -o pid,command | sed -n 's/^ *\([0-9]*\) WindowServer$/\1/p'); do sample $p 1 -mayDie -file /dev/stdout 2> /dev/null | grep '^    ' | cut -c1-200 | head -90 | sed 's/^/UVM-SAMPLE /'; done
done) &
if [ -d /Users/tester ]; then
  i=0; until p=$(ps -axc -o pid,command | sed -n 's/^ *\([0-9]*\) Dock$/\1/p' | head -1); [ -n "$p" ]; do i=$((i + 1)); [ $i -lt 600 ] || { echo UVM-ORDERS no desktop; exit 1; }; sleep 0.2; done
  echo UVM-ORDERS desktop; sleep 3
  case $(sw_vers -productVersion) in 10.[789] | 10.[789].*) as="launchctl bsexec $p" ;; *) as="launchctl asuser 501" ;; esac
  drop='$( = $) = 20; $< = $> = 501; $ENV{HOME} = "/Users/tester"; $ENV{USER} = $ENV{LOGNAME} = "tester"; chdir; exec @ARGV'
  [ -s $t/only ] || $t/uvm-apps list
  $as /usr/bin/perl -e "$drop" $t/uvm-apps test -open $o
else
  export __OSINSTALL_ENVIRONMENT=1 CI_DEFAULT_OPENCL_USAGE=0 HOME=/var/root
  i=0; until [ -e /private/var/tmp/uvm-keychain ] || [ $i = 50 ]; do i=$((i + 1)); sleep 0.1; done
  [ $i -lt 50 ] || { echo UVM-ORDERS no keychain yet; ps -axo pid,ppid,etime,command | sed 's/^/UVM-PS /'; }
  [ ! -x /usr/local/uvm/uvm-show ] || /usr/local/uvm/uvm-show &
  [ -s $t/only ] || $t/uvm-apps list
  $t/uvm-apps test $o
fi
sync
exit 0
