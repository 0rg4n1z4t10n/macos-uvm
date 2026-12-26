# Which answers make macOS keep a shared folder's files right: one VM for each set of answers. The VMM is built from a copy whose
# answers come from the environment: T_OPEN (open flags), T_WRITE (largest write), T_VALID (cache, ms), T_STALE (error for a file
# that is no longer there).
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; down() { "$B/direct-boot.sh" --stop "vm-$1" > /dev/null 2>&1; }; down a
rm -rf vt; cp -R "$W/vmm" vt
python3 - vt/hv/src/lib/fuse_server.c <<'P' || exit 1
import sys
p = sys.argv[1]; s = open(p).read()
for a, b in [("o->flags = fs->auto_inval ? OPEN_KEEP_CACHE : 0;", "o->flags = (uint32_t)atoi(getenv(\"T_OPEN\"));"),
             ("o->max_write = MAX_WRITE;", "o->max_write = (uint32_t)atoi(getenv(\"T_WRITE\"));"),
             ("o->max_pages = MAX_WRITE / 4096;", "o->max_pages = (uint16_t)(atoi(getenv(\"T_WRITE\")) / 4096);"),
             ("		e = node_stat(r->fs, r->node, &st);\n	return (e != 0 ? e : reply_attr(r, &st));", "		e = node_stat(r->fs, r->node, &st);\n	if (e == ESTALE) e = atoi(getenv(\"T_STALE\"));\n	return (e != 0 ? e : reply_attr(r, &st));"),
             ("	bool ours = st->st_uid == fs->owner;\n", "	bool ours = st->st_uid == fs->owner;\n	fs->opt.cache_ms = (uint32_t)atoi(getenv(\"T_VALID\"));\n")]:
    assert s.count(a) == 1, a
    s = s.replace(a, b)
open(p, "w").write(s)
P
make -C vt/hv -j4 > vt.log 2>&1 || { grep -A3 error: vt.log | head; exit 1; }
cat > g1.sh <<'C'
S=/private/tmp/s; mkdir -p $S; /sbin/mount_virtiofs share $S || exit; cd $S/t || exit
rm -rf ./*; r=""; ok() { if [ "$2" = "$3" ]; then r="$r ok:$1"; else r="$r BAD:$1($(echo "$2" | tr '\0\n' '0/' | cut -c1-40))"; fi; }
size() { stat -f %z "$1"; }
for b in 65536 131072 262144 524288 1048576 2097152; do dd if=/dev/zero of=w$b bs=$b count=2 2> /dev/null; ok w$b "$(size w$b)" $((b * 2)); done
head -c 3000000 /dev/urandom > big; ok head "$(size big)" 3000000
ok read "$(dd if=w2097152 bs=2097152 2> /dev/null | wc -c | tr -d ' ')" 4194304
echo one > f; ln f hard; echo two >> hard; ok two-names "$(cat f)" "one
two"
exec 5<> none_runs; echo still > none_runs; ok same-file "$(cat none_runs)" still; rm none_runs; ok removed-open "$(cat <&5)" still; exec 5>&-
exec 6<> open; echo more > open; ok other-handle "$(cat <&6)" more; exec 6>&-
mkdir d; cd /private/tmp; mkdir -p src/x; echo a > src/x/a; tar -c -C src . | tar -x -C s/t/d 2> /dev/null; ok tar "$?$(cat s/t/d/x/a)" 0a; cd s/t
cp /private/tmp/tool ./tool 2> /dev/null; echo x > run.sh; printf '#!/bin/sh\necho ran\n' > run.sh; chmod 755 run.sh; ok run "$(./run.sh)" ran
i=0; while [ $i -lt 200 ]; do echo $i > n$i; i=$((i + 1)); done; ok files "$(ls | grep -c '^n')" 200; rm n*; ok none_runs "$(ls | grep -c '^n')" 0
echo "$r"
C
n=0
try() { # OPEN WRITE VALID STALE
  n=$((n + 1)); local k=v$n r=""
  export T_OPEN=$1 T_WRITE=$2 T_VALID=$3 T_STALE=$4 SHARES="share=$PWD/share" VMM_CORE=$PWD/vt/hv/build/uvm-vmm-core UVM_VMM_FS_TRACE=1
  boot $k "$B/uvm-start" base/disk.img vm-$k > boot-$k.txt 2>&1
  echo "=== open $1, write $2, cache $3 ms, stale $4"
  [ $n = 1 ] && grep -a "fs init" vm-$k/vmm.err
  guest $k "$(cat g1.sh)" 2>&1 | tail -3
  see() { local got; got=$(guest $k "cat /private/tmp/s/t/h 2>&1" | tr '\0' '0' | tr '\n' '/' | cut -c1-40); [ "$got" = "$2/" ] && r="$r ok:$1" || r="$r BAD:$1($got)"; }
  local h=share/t/h
  echo first > $h; see first first
  echo other > $h; see same-size other
  echo "longer text" > $h; see longer "longer text"; sleep 1.2; see longer-later "longer text"
  echo 1 > $h; see shorter 1; sleep 1.2; see shorter-later 1
  echo fourth > $h.new; mv $h.new $h; see replaced fourth; sleep 1.2; see replaced-later fourth
  rm $h; echo fifth > $h; see made-again fifth
  rm $h; [ "$(guest $k '[ -e /private/tmp/s/t/h ] && echo there; ls /private/tmp/s/t | grep "^h$"')" = "" ] && r="$r ok:removed" || r="$r BAD:removed"
  echo sixth > $h; see back sixth
  echo "HOST$r"; grep -a -i panic vm-$k/serial.log | head -2
  down $k
}
try 2 1048576 100 70
try 0 1048576 100 70
try 0 524288 1000 70
try 0 262144 0 2
try 1 131072 100 2
