# Our unmodified kernel against Apple's, same kexts, without OpenCore's VirtualSMC. Three rounds.
cd "$OUT"; . ./kdkroot.txt
K="$GITHUB_WORKSPACE/vmm/kernel"; T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"; set=loaded
[ -f kc/own-loaded.kc ] || set=minimal
echo "ROW tag                  fw kernel   pid1   init  shell (s from VMM start, host clock)"
for v in a b c; do for k in own apple; do
  f=kc/own-$set.kc; [ $k = apple ] && f=kc/$set.kc
  "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"; "$K/kc.sh" put vm/uvmrec.cdr $f > /dev/null
  BOOT_TIMEOUT=100 "$T" $k-$v PID1=1 FB=0 NET=1 VSOCK=1 SMC=1 VMM_FLAGS=-W BOOT_ARGS="serial=3 -unsafe_kernel_text"
  [ $k = own ] && { "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" -t 30 'uname -v; sysctl kern.osversion hw.memsize; ls / | wc -l' 2>&1 | tail -4; grep -a "panic(" vm/serial.log | cut -c1-160; }
done; done 2>&1 | grep --line-buffered -v "Terminated\|sleep 0.05\|vsock.py\|^done"
