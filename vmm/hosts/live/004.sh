export FW=$OUT/bins OSXKVM=$OUT/bins/oc BOOT_TIMEOUT=150
for i in $(seq 35); do
  "$GITHUB_WORKSPACE/vmm/ci/trial.sh" "n$i"
  echo "start $i done at $SECONDS s"
  rm -f "log/serial-n$((i - 1)).log"
done
