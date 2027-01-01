#!/bin/bash
# run.sh [STEP...]: the first try of Intel code on this Mac. Everything goes to the terminal; nothing is written, downloaded or changed but the programs' own permission to run. Steps: engine bits jobs stops names
cd "$(dirname "$0")" || exit 1
steps=${*:-engine bits jobs stops names}
chmod +x engine bits names jobs.arm64 jobs.x86_64 stops.arm64 stops.x86_64

try() {
  local limit=$1 name=$2; shift 2
  echo "== $name"
  SECONDS=0
  perl -e 'alarm shift; exec @ARGV; print "it cannot be started: $!\n"; exit 126' "$limit" "$@" 2>&1
  local how=$?
  [ $how -lt 128 ] || how="ended by signal $((how - 128))"
  echo "-- $name: exit $how, $SECONDS s"
}

echo "first try, $(sw_vers -productVersion) $(sw_vers -buildVersion), $(sysctl -n machdep.cpu.brand_string)"
for step in $steps; do
  case $step in
    engine)
      export ENGINE_ALARM=60 ENGINE_STATS=1
      try 70 "the engine's test kernel, 1 processor" ./engine --kernel test-kernel
      try 70 "the same through the C interface" ./engine --kernel-capi test-kernel
      try 70 "the test kernel for several, 1 processor" ./engine --smp 1 test-kernel-smp
      try 70 "the test kernel for several, 4 processors" ./engine --smp 4 test-kernel-smp ;;
    bits) try 40 "the processor's bits" ./bits ;;
    jobs)
      export ENGINE_ALARM=60 ENGINE_STATS=1
      for round in 1 2; do
        try 60 "jobs, native, round $round" ./jobs.arm64
        try 60 "jobs, Rosetta, round $round" ./jobs.x86_64
        try 60 "jobs, engine, round $round" ./engine jobs.image
      done ;;
    stops)
      try 60 "stops, native" ./stops.arm64
      try 60 "stops, Rosetta" ./stops.x86_64 ;;
    names)
      try 30 "names in Virtualization" ./names
      try 20 "Rosetta's files here" ls -l /usr/libexec/rosetta /Library/Apple/usr/libexec/oah /Library/Apple/usr/share/rosetta /usr/local/libexec/rosetta ;;
    *) echo "no such step: $step" ;;
  esac
done
echo "== done"
