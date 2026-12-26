# Fewer requests for each small file: attributes that hold longer, operations that the device says it doesn't have.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
"$B/direct-boot.sh" --stop vm-y > /dev/null 2>&1; none_runs; h=share/t; mkdir -p $h
rm -rf vt; cp -R "$W/vmm" vt; rm -rf vt/hv/build
python3 - vt/hv/src/lib/fuse_server.c <<'P' || exit 1
import sys
p = sys.argv[1]; s = open(p).read()
for a, b in [("serve(struct request *r)\n{\n", "serve(struct request *r)\n{\n	static const char *not_there;\n	char op[16];\n	if (not_there == NULL && (not_there = getenv(\"T_NOT\")) == NULL)\n		not_there = \"\";\n	snprintf(op, sizeof(op), \",%u,\", r->h->opcode);\n	if (strstr(not_there, op) != NULL)\n		return (ENOSYS);\n")]:
    assert s.count(a) == 1, a
    s = s.replace(a, b)
open(p, "w").write(s)
p = "vt/hv/src/lib/pci_virtio_fs.c"; s = open(p).read(); a = "	watch = share_watch_new(path);\n"; assert s.count(a) == 1
open(p, "w").write(s.replace(a, "	if (getenv(\"T_CACHE\") != NULL)\n		o.cache_ms = (uint32_t)atoi(getenv(\"T_CACHE\"));\n" + a))
P
make -C vt/hv -j4 > vt.log 2>&1 || { grep -A3 error: vt.log | head -40; exit 1; }
export VMM_CORE=$PWD/vt/hv/build/uvm-vmm-core UVM_VMM_FS_TRACE=1; n=0
asked() { # TITLE COMMAND
  l=$(wc -l < vm-$k/vmm.err); t=$(guest $k "$2" 2>&1 | grep real | tr -d '\n'); sleep 0.2
  echo "$1 $t: $(tail -n +$((l + 1)) vm-$k/vmm.err | tr -d '\r' | grep -a "fs request" | sed 's/uvm-vmm: fs request //' | awk '{print $1}' | sort -n | uniq -c | sort -rn | awk '{printf "%s of %s, ", $1, $2} END {print ""}')"
}
for mode in "T_NONE=1" "T_CACHE=1000" "T_CACHE=60000" "T_NOT=,20,30," "T_NOT=,22,23," "T_NOT=,46," "T_CACHE=60000 T_NOT=,20,22,23,30,46,"; do
  n=$((n + 1)); export $mode; begin z$n > /dev/null; echo "=== $mode"; mkdir $h/a; for i in $(seq 50); do echo $i > $h/a/$i; done
  asked made "cd $T; mkdir n; time (i=0; while [ \$i -lt 50 ]; do echo \$i > n/\$i; i=\$((i + 1)); done)"
  asked read "cd $T; time cat a/* > /dev/null"; asked "read again" "cd $T; time cat a/* > /dev/null"
  asked copied "cd $T; time cp -R a b"; asked listed "cd $T; time ls -l b > /dev/null"
  ok same "$(guest $k "cd $T; cat b/* | md5; rm -rf b n; ls")" "$(cat $h/a/* | md5)
a"
  echo one > $h/c; guest $k "cat $T/c; ls -l $T/c" > /dev/null; echo another > $h/c; ok changed "$(guest $k "cat $T/c; ls -l $T/c | awk '{print \$5}'")" "another
8"; echo third > $h/c.new; mv $h/c.new $h/c; ok replaced "$(guest $k "cat $T/c")" third
  guest $k "exec 5< $T/c; cat <&5; sleep 1; cat <&5" > open.txt & p=$!; sleep 0.4; echo more >> $h/c; wait $p; ok "open and longer" "$(cat open.txt)" "third
more"
  guest $k "echo own > $T/c; cat $T/c; echo own2 >> $T/c; cat $T/c; ls -l $T/c | awk '{print \$5}'" > own.txt; ok own "$(cat own.txt)" "own
own
own2
9"
  "$B/direct-boot.sh" --stop vm-z$n > /dev/null 2>&1; none_runs; unset T_NOT T_CACHE; done
