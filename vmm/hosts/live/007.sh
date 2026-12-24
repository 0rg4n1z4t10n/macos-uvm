export FW=$OUT/bins OSXKVM=$OUT/bins/oc BOOT_TIMEOUT=150 VMDIR=$OUT/vm26
"$GITHUB_WORKSPACE/vmm/ci/vmsh.py" 'sw_vers; uname -a; df -h /'
for i in $(seq 35); do
  "$GITHUB_WORKSPACE/vmm/ci/trial.sh" "n$i" 2> /dev/null
  echo "start $i done at $SECONDS s, $(memory_pressure -Q | tail -1), $(vm_stat | awk '/wired/ {print $4 * 4096 / 1e6 " MB wired"}')"
  rm -f "log/serial-n$((i - 1)).log"
done
