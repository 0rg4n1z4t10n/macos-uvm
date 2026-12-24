# Sourced by live scripts. rounds NAME...: three rounds of boots, each starting one name further, so that no
# variant always follows the same one. The script defines variant NAME, which sets the array opts (trial.sh
# settings) and may swap files. Then a stage-by-stage comparison of each name with the first.
K=$GITHUB_WORKSPACE/vmm/kernel T=$GITHUB_WORKSPACE/vmm/ci/trial.sh
base=(PID1=1 FB=0 NET=1 VSOCK=1 SMC=1 VMM_FLAGS=-W)
use_kc() { "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"; "$K/kc.sh" put vm/uvmrec.cdr "kc/$1.kc" > /dev/null || { echo "collection $1 not installed"; exit 1; }; }
rounds() {
  local names=("$@") n=$# v i k
  echo "ROW tag                  fw kernel   pid1   init  shell (s from VMM start, host clock)"
  for v in 0 1 2; do for ((i = 0; i < n; i++)); do
    k=${names[(i + v) % n]}; opts=(); variant "$k"
    "$T" "$k-$v" "${base[@]}" ${opts[@]+"${opts[@]}"}
  done; done 2>&1 | grep --line-buffered -v "Terminated\|sleep 0.05\|vsock.py\|^done"
  for k in "${names[@]:1}"; do echo "== ${names[0]} | $k"; python3 "$K/stages.py" log/serial-"${names[0]}"-?.log -- log/serial-"$k"-?.log; done
}
