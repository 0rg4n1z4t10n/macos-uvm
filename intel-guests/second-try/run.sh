#!/bin/bash
# run.sh [STEP...]: our Intel VM on this Apple silicon Mac, with kernels that we built ourselves. Needs nothing from the network and changes nothing; what it
# writes goes to results/ beside it (a few MB). Each start is ended after its time. Steps: devices mavericks sequoia several
cd "$(dirname "$0")" || exit 1
steps=${*:-devices mavericks sequoia several}
starts=${STARTS:-5} uuid=5a6b7c8d-0123-4567-89ab-cdef01234567 id=00112233445566778899aabbccddeeff
mkdir -p results
chmod +x ts uvm-vmm-core

vm() { # NAME SECONDS TEXT PROCESSORS MB OPTIONS...
  local name=$1 seconds=$2 text=$3 cpus=$4 mb=$5; shift 5
  ./ts "$seconds" "$text" ./uvm-vmm-core -A -H -P -u -w -c "$cpus" -m "${mb}M" -s 0:0,hostbridge "$@" > "results/$name.txt"
  echo "$name: $(tail -1 "results/$name.txt")"
}

xnu() { # NAME PROCESSORS ROUND
  UVM_VMM_RAMDISK=init vm "$1-$2-$3" 30 'UVM-INIT done' "$2" 1024 -s 31,lpc -l com1,stdio -f "kcboot,$1.kernel,$uuid,serial=3 debug=0x8 rd=md0"
}

echo "second try, $(sw_vers -productVersion) $(sw_vers -buildVersion), $(sysctl -n machdep.cpu.brand_string)"
for step in $steps; do
  echo "== $step"
  case $step in
    devices)
      perl -e 'print substr("uvm\n" x 308642, 0, 1234567)' > results/ramdisk
      dd if=/dev/zero of=results/disk bs=1048576 count=1 2> /dev/null
      for cpus in 1 4; do
        UVM_VMM_SYSTEM_ID=$id UVM_VMM_RAMDISK=results/ramdisk vm "devices-$cpus" 90 '^DONE' $cpus 512 -s 31,lpc -l com1,stdio -s 4,ahci-hd,results/disk -s 5,virtio-rnd \
          -f "kcboot,test-kernel.kc,$uuid,kvm uuid=$uuid system-id=$id ramdisk=1234567 megabytes=512"
        grep -hE ' (FAIL|DONE) ' "results/devices-$cpus.txt"
      done ;;
    mavericks) for ((n = 1; n <= starts; n++)); do xnu mavericks 1 $n; done ;;
    sequoia) for ((n = 1; n <= starts; n++)); do xnu sequoia 1 $n; done ;;
    several) for ((n = 1; n <= starts; n++)); do xnu mavericks 4 $n; xnu sequoia 4 $n; done ;;
    *) echo "no such step: $step" ;;
  esac
done
echo "== done"
