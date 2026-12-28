#!/bin/bash
# run.sh [STEP...]: our Intel VM on this Apple silicon Mac. Changes nothing on the Mac; what it writes goes to results/ and apple/ beside it. Each start is
# ended after its time. Steps: devices mavericks sequoia where kept several (kernels that we built ourselves, nothing from the network, a few MB), then apple:
# Apple's own recovery system of an Intel macOS (VERSION, default 10.15.7), 0.5 GB from Apple's server once and about 2 GB of disk under apple/; then
# speed: the same small jobs in it, under Rosetta and on the Mac itself, 3 min, and a table in results/speed.txt; and
# agent: it starts with our own first program in place of launchd and answers commands from the Mac, on a network of its own that leads nowhere, 2 min; and
# screen: it starts as usual, not to a shell, with a screen that nobody sees but the pictures in results/screen/, 2 min.
cd "$(dirname "$0")" || exit 1
steps=${*:-devices mavericks sequoia where kept several apple speed agent screen}
starts=${STARTS:-5} uuid=5a6b7c8d-0123-4567-89ab-cdef01234567 id=00112233445566778899aabbccddeeff
mkdir -p results
export UVM_VMM_ENGINE_WHERE=1
chmod +x ts uvm-vmm-core recovery fetch.sh speed.arm64 speed.x86_64 agent gvproxy

vm() { # NAME SECONDS TEXT PROCESSORS MB OPTIONS...
  local name=$1 seconds=$2 text=$3 cpus=$4 mb=$5; shift 5
  ./ts "$seconds" "$text" ./uvm-vmm-core -A -H -P -u -w -U "$uuid" -c "$cpus" -m "${mb}M" -s 0:0,hostbridge "$@" > "results/$name.txt"
  echo "$name: $(tail -1 "results/$name.txt")"
}

xnu() { # NAME PROCESSORS ROUND
  UVM_VMM_RAMDISK=init vm "$1-$2-$3" 30 'UVM-INIT done' "$2" 1024 -s 31,lpc -l com1,stdio -f "kcboot,$1.kernel,$uuid,serial=3 debug=0x8 rd=md0"
}

base() {
  version=${VERSION:-10.15.7}
  [ -s "apple/$version/boot-uuid" ] && return
  mkdir -p "apple/$version"
  ./fetch.sh "$version" "apple/$version/base.dmg" && ./recovery "apple/$version/base.dmg" "apple/$version" || { rm -rf "apple/$version"; echo "apple: no $version"; return 1; }
  rm -f "apple/$version/base.dmg"
}

# The program comes on a disk of its own and is run from the recovery's, a copy that is thrown away.
speed() { # NAME ROUNDS JOB
  cp -c "apple/$version/disk.img" results/apple.img 2> /dev/null || cp "apple/$version/disk.img" results/apple.img
  UVM_VMM_SYSTEM_ID=$id UVM_VMM_SMC=1 SAY="(sh|bash|root)[^\n]*# \$=d=1;[ -e /dev/disk1s1 ]&&d=0;/sbin/mount -uw /;/bin/cat /dev/disk\$d>/s;/bin/chmod 755 /s;/s $2 $3;echo SPEED-END;/sbin/reboot -q" \
    vm "$1" 90 '^SPEED-END' 1 2048 -s 3,ahci-hd,results/apple.img -s 4,ahci-hd,results/speed.img -s 31,lpc -l com1,stdio \
    -f "kcboot,apple/$version/boot.kc,$(cat "apple/$version/boot-uuid"),serial=3 debug=0x8 -v -s"
  rm -f results/apple.img
}

# Single user, so that Apple's own launchd gives a shell on the serial port and nothing of the disk is changed beforehand.
apple() { # NAME PROCESSORS ARGUMENTS, with the processor's model in UVM_VMM_CPU_MODEL
  cp -c "apple/$version/disk.img" results/apple.img 2> /dev/null || cp "apple/$version/disk.img" results/apple.img
  UVM_VMM_SYSTEM_ID=$id UVM_VMM_SMC=1 \
    SAY='(sh|bash|root)[^\n]*# $=echo UVM-FIRST; /usr/bin/sw_vers; /usr/bin/uname -a
ProductVersion=/sbin/mount; /bin/ls /; echo UVM-LAST; /sbin/reboot -q' \
    vm "$1" 150 '^UVM-FIRST' "$2" 2048 -s 3,ahci-hd,results/apple.img -s 31,lpc -l com1,stdio -f "kcboot,apple/$version/boot.kc,$(cat "apple/$version/boot-uuid"),serial=3 debug=0x8 $3"
  rm -f results/apple.img
}

# What vmm/hostbase/base-spec.sh does to a base of macOS 10.x, done by the recovery itself, once, from a shell: our first program is the disk's launchd.
agent_base() {
  [ -s "apple/$version/agent.img" ] && return
  local part n=0
  cp guest/install.sh results/parts.img
  for part in uvm-init lookup uvm-pid1; do n=$((n + 1)); dd if="guest/$part" of=results/parts.img bs=1048576 seek=$n conv=notrunc 2> /dev/null; done
  dd if=/dev/zero of=results/parts.img bs=1 count=1 seek=4194303 conv=notrunc 2> /dev/null
  cp -c "apple/$version/disk.img" results/agent.img 2> /dev/null || cp "apple/$version/disk.img" results/agent.img
  UVM_VMM_SYSTEM_ID=$id UVM_VMM_SMC=1 SAY="(sh|bash|root)[^\n]*# \$=d=1;[ -e /dev/disk1s1 ]&&d=0;/sbin/mount -uw /;/bin/cat /dev/disk\$d>/s;exec /bin/sh /s" \
    vm agent-base 90 '^UVM-BASE made' 1 2048 -s 3,ahci-hd,results/agent.img -s 4,ahci-hd,results/parts.img -s 31,lpc -l com1,stdio \
    -f "kcboot,apple/$version/boot.kc,$(cat "apple/$version/boot-uuid"),serial=3 debug=0x8 -v -s"
  rm -f results/parts.img
  grep -q '[0-9] UVM-BASE made' results/agent-base.txt && mv results/agent.img "apple/$version/agent.img"
}

# A start on results/agent.img. gvproxy is the other end of the network card: its answers come from its own table, and it opens no port on the Mac.
agent() { # ROUND PROCESSORS
  local net=${TMPDIR:-/tmp} card=() switch=
  net=${net%/}/uvm-n
  rm -f "$net" "$net.vm"; rm -rf results/line; ./agent make results/line
  ./gvproxy -config guest/net.yaml -listen-vfkit "unixgram://$net" > "results/agent-$1-net.txt" 2>&1 & switch=$!
  for ((n = 0; n < 50; n++)); do [ -S "$net" ] && { card=(-s "6,virtio-tap,unixgram=$net"); break; }; sleep 0.1; done
  [ ${#card[@]} -gt 0 ] || echo "agent-$1: no network, results/agent-$1-net.txt says why"
  UVM_VMM_SYSTEM_ID=$id UVM_VMM_SMC=1 UVM_VMM_NOT_LOADED=com.apple.nke.applicationfirewall UVM_VMM_ENGINE_KEPT=results/agent.kept \
    vm "agent-$1" 60 'Darwin Kernel Version' "$2" 2048 -W -s 3,ahci-hd,results/agent.img -s 5,ahci-hd,results/line/line.img ${card[@]+"${card[@]}"} -s 31,lpc -l com1,stdio \
    -f "kcboot,apple/$version/boot.kc,$(cat "apple/$version/boot-uuid"),serial=3 debug=0x8 keepsyms=1 uvm.line=disk" > /dev/null &
  local start=$!
  ./agent run results/line 55 guest/steps > "results/agent-$1-steps.txt" 2>&1
  wait $start
  kill $switch 2> /dev/null; wait $switch 2> /dev/null
  rm -rf "$net" "$net.vm" results/line
  grep -v 'DNS servers' "results/agent-$1-net.txt" > results/net.new; mv results/net.new "results/agent-$1-net.txt"
  echo "agent-$1, $2 processors: $(awk '/ AGENT there/ { a = $1 } / STATUS / && !b { b = $1 } / AGENT stops/ { c = $1 } END { print "agent after " a " ms, first command answered after " b ", stop asked at " c }' "results/agent-$1-steps.txt"), $(tail -1 "results/agent-$1-steps.txt"), $(tail -1 "results/agent-$1.txt")"
  grep -h 'panic(cpu' "results/agent-$1.txt"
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
    where) for k in mavericks sequoia; do UVM_VMM_ENGINE_TALLY=results/where-$k-tally.txt xnu $k 1 where; done ;;
    kept) for k in mavericks sequoia; do
        rm -f results/$k.kept
        for ((n = 0; n <= starts; n++)); do UVM_VMM_ENGINE_KEPT=results/$k.kept xnu $k 1 kept-$n; done
      done ;;
    several) for ((n = 1; n <= starts; n++)); do xnu mavericks 4 $n; xnu sequoia 4 $n; done ;;
    apple)
      base || continue
      # The kernel's drivers choose by the processor's model, so the first one with which it gets to the shell is taken: Coffee Lake, Ivy Bridge, Penryn.
      case $version in 10.9.* | 10.1[0-2].*) models=${MODELS:-306a9 10677} ;; *) models=${MODELS:-906ea 306a9 10677} ;; esac
      for UVM_VMM_CPU_MODEL in $models; do
        export UVM_VMM_CPU_MODEL
        rm -f "results/apple-$version.kept"
        UVM_VMM_ENGINE_KEPT=results/apple-$version.kept apple "apple-$version-$UVM_VMM_CPU_MODEL" 1 '-v -s'
        tail -1 "results/apple-$version-$UVM_VMM_CPU_MODEL.txt" | grep -q ' ms' && break
      done
      tail -1 "results/apple-$version-$UVM_VMM_CPU_MODEL.txt" | grep -q ' ms' || { echo "apple: $version doesn't start"; continue; }
      UVM_VMM_ENGINE_KEPT=results/apple-$version.kept apple "apple-$version-again" 1 '-v -s'
      UVM_VMM_ENGINE_TALLY=results/where-apple-tally.txt apple "apple-$version-where" 1 '-v -s'
      apple "apple-$version-several" 4 '-v -s' ;;
    speed)
      base || continue
      { cat speed.x86_64; head -c 131072 /dev/zero; } | head -c 131072 > results/speed.img
      ./speed.arm64 5 > results/speed-mac.txt
      ./speed.x86_64 5 > results/speed-rosetta.txt
      for model in 306a9 906ea; do UVM_VMM_CPU_MODEL=$model speed "speed-vm-$model" 5 ""; done
      UVM_VMM_CPU_MODEL=906ea UVM_VMM_SAME_ADDRESSES=1 speed "speed-vm-same" 5 ""
      for job in ${JOBS:-none $(awk '{ print $2 }' results/speed-mac.txt)}; do
        UVM_VMM_CPU_MODEL=906ea UVM_VMM_ENGINE_TALLY=results/speed-tally-$job.txt speed "speed-where-$job" 3 "$job"
      done
      awk 'BEGIN { print "best of 5, ns a step      Mac   Rosetta  VM, SSE  VM, AVX  VM/Rosetta  VM, same addresses" } / *SPEED [a-z]+ / { sub(/.*SPEED /, ""); v[$1, FILENAME] = $2; if (!($1 in seen)) { seen[$1]; name[++n] = $1 } }
        END { for (i = 1; i <= n; i++) { j = name[i]; r = v[j, ARGV[2]]; a = v[j, ARGV[4]]; printf "%-16s %12.2f %9.2f %8.2f %8.2f %8.2f %12.2f\n", j, v[j, ARGV[1]], r, v[j, ARGV[3]], a, r ? a / r : 0, v[j, ARGV[5]] } }' \
        results/speed-mac.txt results/speed-rosetta.txt results/speed-vm-306a9.txt results/speed-vm-906ea.txt results/speed-vm-same.txt | tee results/speed.txt ;;
    agent)
      base || continue
      export UVM_VMM_CPU_MODEL=906ea
      rm -f results/agent.kept
      agent_base || { echo "agent: no base, $(tail -1 results/agent-base.txt)"; continue; }
      cp -c "apple/$version/agent.img" results/agent.img 2> /dev/null || cp "apple/$version/agent.img" results/agent.img
      agent 1 1; agent 2 1; agent 3 4; agent 4 4
      rm -f results/agent.img
      grep -h KEPT results/agent-[1-4]-steps.txt ;;
    screen)
      base || continue
      cp -c "apple/$version/disk.img" results/apple.img 2> /dev/null || cp "apple/$version/disk.img" results/apple.img
      rm -rf results/screen; mkdir results/screen
      UVM_VMM_SYSTEM_ID=$id UVM_VMM_SMC=1 UVM_VMM_CPU_MODEL=906ea vm "screen" "${SCREEN:-100}" 'fbuf: picture changed' 4 4096 -s 3,ahci-hd,results/apple.img -s 4,fbuf,w=1280,h=800,dump=results/screen \
        -s 31,lpc -l com1,stdio -f "kcboot,apple/$version/boot.kc,$(cat "apple/$version/boot-uuid"),serial=3 debug=0x8"
      rm -f results/apple.img
      for picture in results/screen/*.ppm; do sips -s format png "$picture" --out "${picture%.ppm}.png" > /dev/null 2>&1 && rm "$picture"; done
      ls results/screen ;;
    *) echo "no such step: $step" ;;
  esac
done
echo "== done"
