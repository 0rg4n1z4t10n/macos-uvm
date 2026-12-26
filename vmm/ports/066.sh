# Attributes of files that macOS keeps for a second (hold=), against none, in turns.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
pkill -f uvm-vmm-core; none_runs; h=share/t; mkdir -p $h; rm -rf vt; cp -R "$W/vmm" vt; rm -rf vt/hv/build
python3 - <<'P' || exit 1
p = "vt/hv/src/lib/pci_virtio_fs.c"; s = open(p).read(); a = "	watch = share_watch_new(path);\n"; assert s.count(a) == 1
open(p, "w").write(s.replace(a, "	if (getenv(\"T_HOLD\") != NULL)\n		o.hold_ms = (unsigned)atoi(getenv(\"T_HOLD\"));\n" + a))
P
make -C vt/hv -j4 > vt.log 2>&1 || { grep -A3 error: vt.log | head -40; exit 1; }
export VMM_CORE=$PWD/vt/hv/build/uvm-vmm-core
t() { guest $k "cd $T; time ($1) > /dev/null 2>&1" 2>&1 | awk '/real/ {sub("0m", "", $2); printf "%s ", $2}'; }
for i in 1 2 3 4; do for T_HOLD in 0 1000; do export T_HOLD; k=aq$i-$T_HOLD; begin $k > /dev/null
  mkdir $h/a; for f in $(seq 50); do echo $f > $h/a/$f; done; rm -rf $h/z; cp -R /usr/share/zoneinfo/America $h/z
  echo "hold $T_HOLD: 50 made $(t 'mkdir n; for f in $(seq 50); do echo $f > n/$f; done')read $(t 'cat a/*')again $(t 'cat a/*')copied $(t 'cp -R a b')listed $(t 'ls -lR z')tar $(t 'tar cf /private/tmp/z.tar z')untar $(t 'mkdir u; tar xf /private/tmp/z.tar -C u')removed $(t 'rm -r u b n')"
  "$B/direct-boot.sh" --stop vm-$k > /dev/null 2>&1; none_runs; done; done
