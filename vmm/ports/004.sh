# What 002 found, one step at a time with the requests behind it: EINVAL from head and tar, a file with two names, one that was
# removed while open, and a file that changed on the host.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; k=a; mkdir -p share/t
t() { # TITLE MOST COMMAND
  local n; n=$(wc -l < vm-$k/vmm.err); echo "=== $1"
  guest $k "cd /private/tmp/s/t; $3" 2>&1 | sed 's/^/GUEST /'
  tail -n +$((n + 1)) vm-$k/vmm.err | grep -a "fs request" | sed 's/uvm-vmm: fs request/ /' | grep -v "^  17 " > trace.txt; wc -l < trace.txt; head -"$2" trace.txt
}
t "head" 30 'head -c 70000 /dev/urandom > big; ls -l big'
t "dd 1m" 20 'dd if=/dev/zero of=dd bs=1m count=2 2>&1 | tail -1; ls -l dd'
t "cat" 20 'cat /private/tmp/tool > cat; ls -l cat /private/tmp/tool'
t "tar x" 40 'mkdir d; cd /private/tmp; mkdir -p src; echo a > src/a; tar -c -C src . | tar -x -C s/t/d; ls -la s/t/d'
t "cp" 30 'cp /private/tmp/tool cp; ls -l cp'
t "two names" 60 'echo one > f; ln f hard; echo two >> hard; cat f; ls -li f hard'
t "two names later" 20 'cat f; ls -li f hard'
t "removed while open" 60 'exec 5<> none_runs; echo still > none_runs; rm none_runs; cat <&5'
echo "first" > share/t/host; t "from the host" 20 'cat host'
echo "second, and longer" > share/t/host; t "changed on the host" 20 'cat host; ls -l host; cat host'
sleep 2; t "two seconds later" 20 'cat host; ls -l host'
echo third > share/t/host.new; mv share/t/host.new share/t/host; t "replaced on the host" 20 'cat host; sleep 1; cat host'
