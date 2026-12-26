# On 001's guest: what our programs and the shell see through the shared folder, and a server of the guest through the published ports.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; k=a
tree_sum() { (cd "$1" && find . -type f -exec shasum -a 256 {} + | LC_ALL=C sort | shasum -a 256 | cut -c1-64); }
python3 "$B/uvmctl.py" --vsock vm-$k put tool /private/tmp/tool || exit 1
port() { grep -a "port .*-> $1\$" vm-$k/vmm.err | head -1 | grep -o '[0-9.]*:[0-9]* ->' | cut -d' ' -f1; }
echo "== the guest's side of the folder"
cat > folder.sh <<'C'
S=/private/tmp/s; chmod 755 /private/tmp/tool
tree_sum() { (cd "$1" && find . -type f -exec shasum -a 256 {} + | LC_ALL=C sort | shasum -a 256 | cut -c1-64); }
echo "guest reads $(tree_sum $S/from-host)"; echo "read-only one $(tree_sum /private/tmp/l/from-host)"
(echo x > /private/tmp/l/new) 2>&1 | head -1; [ -e $S/new ] && echo "WRONG: wrote to the read-only one"
cat $S/etc-link/marker 2>&1 | head -1
cat "$S/from-host/Größe"; ls -la $S/from-host | sed -n 2,5p; xattr -l $S/from-host/1
mkdir -p $S/from-guest/a/b; cd $S/from-guest || exit
head -c 5000000 /dev/urandom > big; cp big a/copy; cmp big a/copy && echo "copied"
mv a c; mv c/b d; cmp big c/copy && echo "renamed"
echo one > f; ln f c/hard; echo two >> c/hard; echo "hard link: $(cat f | tr '\n' ' ')"; rm f
ln -s c/hard soft; echo "symbolic link: $(cat soft | tr '\n' ' ')"
exec 5<> none_runs; echo still > none_runs; rm none_runs; echo "removed and open: $(cat <&5)"; exec 5>&-
echo 1 > swap; echo 22 > swap.new; mv swap.new swap; echo "replaced: $(cat swap)"
chmod 700 swap; touch -t 200102030405.06 swap; stat -f 'mode and time: %Lp %Sm %z' swap
xattr -w user.x value swap; echo "attribute: $(xattr -p user.x swap 2>&1)"
mkdir many; i=0; while [ $i -lt 1000 ]; do echo $i > many/$i; i=$((i + 1)); done; ls many | wc -l; rm many/1*; ls many | wc -l
echo grown > "Übung"; cat "Übung"; ls
tar -c -C $S/from-host . | tar -x -C d; echo "unpacked $(tree_sum d)"
df -h $S | tail -1
for i in 1 2 3 4; do /private/tmp/tool files $S/random$i 5 2>&1 & done; wait; rm $S/random*
mkdir -p /Users/runner/work 2>&1; ls -ld /Users/runner/work; mount | head -5
C
guest $k "$(cat folder.sh)" 2>&1 | sed 's/^/GUEST /'
echo "host has $(tree_sum share/from-host), from the guest $(tree_sum share/from-guest)"; ls -la share/from-guest | head -20; xattr -l share/from-guest/swap; ls share/from-guest | xxd | head -8
guest $k "cd /private/tmp/s/from-guest; $(declare -f tree_sum); tree_sum ." | sed 's/^/GUEST /'
echo "== a change on the host"
echo "from the host" > share/changed.new; mv share/changed.new share/changed; guest $k 'cat /private/tmp/s/changed'
echo "again, longer than before" > share/changed; sleep 1; guest $k 'cat /private/tmp/s/changed'
echo "== ports"
A=$(port 80) E=$(port 81) N=$(port 82); echo "80 at $A, 81 at $E, 82 at $N"
guest $k '/private/tmp/tool serve tcp:127.0.0.1:81 > /dev/null 2>&1 < /dev/null & sleep 0.3; echo served'
./tool echo tcp:$E 50000000 4; ./tool trips tcp:$E 2000; ./tool calls tcp:$E 500; ./tool refused tcp:$N
guest $k "mkdir -p /private/tmp/www; echo hello > /private/tmp/www/index.html; ls /usr/bin/perl /usr/bin/python3 /usr/sbin/httpd 2>&1"
guest $k "/usr/bin/perl -MIO::Socket::INET -e 'fork && exit; close STDOUT; close STDERR; \$s = IO::Socket::INET->new(LocalAddr => \"127.0.0.1\", LocalPort => 80, Listen => 5, ReuseAddr => 1) or die; while (\$c = \$s->accept) { while (<\$c>) { last if /^\r?\$/ } print \$c \"HTTP/1.0 200 OK\r\n\r\nhello from the guest\n\"; close \$c }' ; sleep 0.3"
curl -sS -m 10 http://$A/
grep -a "port\|problem\|warn" vm-$k/vmm.err | tail -5; grep -a -i panic vm-$k/serial.log | head -3
