# For the firmware work: today's BHYVE.fd against BHYVE-min.fd, which doesn't fill freed memory with a pattern. Three rounds.
cd "$OUT"; T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"; "$GITHUB_WORKSPACE/vmm/kernel/kc.sh" put vm/uvmrec.cdr kc/apple.kc > /dev/null
git clone -q --depth 1 -b vmm-logs/bins-0e4031d39ef1-49c0777b81f8 "https://github.com/$GITHUB_REPOSITORY" bins; ls -la bins
echo "ROW tag                  fw kernel   pid1   init  shell (s from VMM start, host clock)"
for v in a b c; do
  "$T" full-$v PID1=1 FB=0 FWNAME=BHYVE
  "$T" nofill-$v PID1=1 FB=0 FW="$OUT/bins" FWNAME=BHYVE-min
done 2>&1 | grep --line-buffered -v "Terminated\|sleep 0.05\|vsock.py\|^done"
