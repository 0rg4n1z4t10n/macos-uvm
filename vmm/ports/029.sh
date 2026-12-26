# How long it takes to pass on many changes, without and with the requests shown.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
"$B/direct-boot.sh" --stop vm-j > /dev/null 2>&1; "$B/direct-boot.sh" --stop vm-k > /dev/null 2>&1; none_runs; h=share/t
round() { # FILES
  mkdir -p $h/m; for i in $(seq "$1"); do echo $i > $h/m/$i; done; sleep 1; echo "=== $1 files: first read"
  guest $k "cd $T/m; time cat * | md5" 2>&1 | grep -v "^$\|user\|sys"
  python3 - "$h/m" "$1" <<'P'
import sys
for i in range(1, int(sys.argv[2]) + 1): open("%s/%d" % (sys.argv[1], i), "w").write("%d\n" % (i * 7))
P
  local n t w; n=$(wc -l < vm-$k/vmm.err); w=$(cat $(ls $h/m | LC_ALL=C sort | sed "s,^,$h/m/,") | md5); t=$(now); guest $k true; python3 -c "import time; print('settled after %.2f s' % (time.time() - $t))"
  ok "changed" "$(guest $k "cd $T/m; cat * | md5")" "$w"
  tail -n +$((n + 1)) vm-$k/vmm.err | grep -a "fs changes" | head -20; rm -r $h/m; sleep 1
}
export UVM_VMM_FS_TRACE=2; begin l; round 300; round 3000
"$B/direct-boot.sh" --stop vm-l > /dev/null 2>&1; none_runs
export UVM_VMM_FS_TRACE=1; begin m; round 20
grep -a -A3 "uvm-forget" vm-m/vmm.err | sed 's/uvm-vmm: fs request//' | cut -c1-90 | tail -24
grep -a "uvm-forget" vm-m/vmm.err | sed 's/.*forget:[0-9a-f]*:\([0-9]*\)".*/\1/' | sort | uniq -c | sort -rn | head -4
