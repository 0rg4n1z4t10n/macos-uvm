#!/bin/bash
# run.sh [STEP...]: our Intel VM on this Apple silicon Mac, uvm-vmm-core or the one that VMM names. Changes nothing on the Mac; what it writes goes to results/ and apple/ beside it. Each start is
# ended after its time. Steps: devices mavericks sequoia where kept several (kernels that we built ourselves, nothing from the network, a few MB), then apple:
# Apple's own recovery system of an Intel macOS (VERSION, default 10.15.7), 0.5 GB from Apple's server once and about 2 GB of disk under apple/; then
# speed: the same small jobs in it, under Rosetta and on the Mac itself, 3 min, and a table in results/speed.txt; and
# gaps: only when asked for. Five of those jobs for some seconds each, with what the VM does in them, 1 min; then
# fixed: how long a program takes to start there when macOS gives it the same addresses each time, 1 min; then
# agent: it starts with our own first program in place of launchd and answers commands from the Mac, on a network of its own that leads nowhere, 2 min; then
# build: Apple's command line tools for that macOS, 0.4 GB from Apple's server once, and a part of uvm built with them in the VM, with random addresses
# for programs and with fixed ones, 10 min; and
# screen: it starts as usual, not to a shell, with a screen that nobody sees but the pictures in results/screen/, 2 min; and
# window: the same with our agent as one of its services, which presses a key, opens Terminal and types into it, 4 min; and
# alone: Terminal at once, without the two jobs that start Apple's installer, 2 min; and
# quick: the same without Apple's 25 RAM disks at the start, and with the lists of drivers made beforehand by Apple's own kextcache, QUICK (3) times from the same disk, 4 min, with programs at the same addresses
# each time (FIXED=0 without); and
# small: the same without eleven services of Apple's that start by themselves and that no window asks for, 4 min; and
# linked: the same with a kernel file that has the drivers in it which such a start loads, made in the first of five starts, the last two with Apple's again, by Apple's own kextcache, 6 min; and
# cached: as small, with a cache of the system's libraries as a full macOS has one, made once by Apple's own update_dyld_shared_cache, about 10 min; linked then has it too.
# For those seven, macOS up to 10.15 needs two values that Intel Macs have in their SMC. For a Mac that doesn't give them, KEYS (default ~/smc-keys) is a file
# that holds them, 64 bytes.
# old: only when asked for. The recovery systems of 10.12.6, 10.11.6, 10.10.5 and 10.9.5, or of OLD, from Apple's recovery service, 0.5 GB each once, and
# each started once to a shell, about 3 min each.
# old-screen: only when asked for. The same four as Apple starts them, with a screen, 10 min.
# old-terminal: only when asked for. The same (OLD="10.12.6 ... 10.7.5") without Apple's language window: Terminal alone, three starts each, about 4 min for each version.
# old-cached: only when asked for. As old-terminal, on a disk 1 GB larger, with a cache of the system's libraries as a full macOS has one, made once by Apple's own
# update_dyld_shared_cache in the VM: some minutes more for each version. With STACKS=1 what Terminal and the window server wait for, five times a second (uvm-stacks);
# the same for quick, small, cached and linked.
# snow: only when asked for. The kernel of 10.6.8 from Apple's update, 337 MB once, without drivers, up to our own first program.
# old-full: only when asked for. All of 10.8.5 and 10.7.5, or with OLD also 10.12.6, 10.11.6 and 10.10.5, 4.4 to 5.7 GB each from Apple's server once, put on a disk by Apple's own installer in the VM, then four starts up to
# the desktop as in full. Some 40 min each the first time and 41 GB of free room, 12 GB kept.
# full-build: only when asked for, needs full's system and build's tools. The build in all of macOS, three times 3 min, BUILDS="random again once fixed",
# again being random once more with what the start before has kept.
# full: only when asked for. All of macOS (10.15.7, or VERSION 10.14.6 or 10.13.6), 5 to 8 GB from Apple's server once, put on a disk in the VM, then four starts up to the
# desktop: the first makes a user "tester", the others log in by themselves and open Terminal. Some 40 min the first time and 52 GB of free room, 19 GB kept.
cd "$(dirname "$0")" || exit 1
steps=${*:-devices mavericks sequoia where kept several apple speed fixed agent build screen window alone quick small cached linked}
starts=${STARTS:-5} uuid=5a6b7c8d-0123-4567-89ab-cdef01234567 id=00112233445566778899aabbccddeeff
mkdir -p results
export UVM_VMM_ENGINE_WHERE=1 UVM_VMM_ENGINE_CENSUS=1
export UVM_VMM_DTRACE=${DTRACE:-0} UVM_VMM_PAGE_CHECKS=${PAGE_CHECKS:-0} # DTRACE=1 PAGE_CHECKS=1: as Apple's kernel does it
chmod +x ts uvm-vmm-core recovery fetch.sh speed.arm64 speed.x86_64 agent gvproxy payload tools.sh starts.arm64 starts.x86_64

vm() { # NAME SECONDS TEXT PROCESSORS MB OPTIONS...
  local name=$1 seconds=$2 text=$3 cpus=$4 mb=$5; shift 5
  ./ts "$seconds" "$text" "${VMM:-./uvm-vmm-core}" -A -H -P -u -w -U "$uuid" -c "$cpus" -m "${mb}M" -s 0:0,hostbridge "$@" > "results/$name.txt"
  echo "$name: $(tail -1 "results/$name.txt")"
}

xnu() { # NAME PROCESSORS ROUND
  UVM_VMM_RAMDISK=init vm "$1-$2-$3" 30 'UVM-INIT done' "$2" 1024 -s 31,lpc -l com1,stdio -f "kcboot,$1.kernel,$uuid,serial=3 debug=0x8 rd=md0"
}

base() {
  version=${VERSION:-10.15.7}
  # The window server waits until no driver is busy. Up to 10.13 Bluetooth's is for 30 s, looking for its chip, and a power driver for 5 s, waiting for another (10.13: in agent).
  # 10.8's ApplePolicyControl, for Macs with two graphics cards, reads through a null pointer here.
  # 10.7's driver for the processor's power states uses MONITOR without asking whether there is one.
  unset UVM_VMM_NOT_LOADED
  case $version in 10.7* | 10.8* | 10.9* | 10.1[0-2]*) export UVM_VMM_NOT_LOADED=com.apple.iokit.IOBluetoothFamily,com.apple.driver.ACPI_SMC_PlatformPlugin,com.apple.driver.ApplePolicyControl ;; esac
  case $version in 10.7*) UVM_VMM_NOT_LOADED+=,com.apple.driver.AppleIntelCPUPowerManagement,com.apple.driver.AppleIntelCPUPowerManagementClient ;; esac
  if [ -s "apple/$version/boot-uuid" ]; then
    [ -s "apple/$version/kernel" ] || ./recovery plain "apple/$version/boot.kc" "apple/$version/kernel"
    return
  fi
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
ProductVersion=/usr/sbin/ioreg -w 0 | /usr/bin/grep "busy [1-9]"; /sbin/mount; /bin/ls /; echo UVM-LAST; /sbin/reboot -q' \
    vm "$1" 150 '^UVM-FIRST' "$2" 2048 -s 3,ahci-hd,results/apple.img -s 31,lpc -l com1,stdio -f "kcboot,apple/$version/boot.kc,$(cat "apple/$version/boot-uuid"),serial=3 debug=0x8 $3"
  rm -f results/apple.img
}

# A disk with programs of ours that the recovery installs itself, once, from a shell: SCRIPT is what it runs there.
made_base() { # NAME SCRIPT PROGRAM...
  local name=$1 part n=0 made; shift
  made=$(cd guest && cat "${@%files.bom}" 2> /dev/null | cksum)
  [ -s "apple/$version/$name.img" ] && [ "$(cat "apple/$version/$name.sum" 2> /dev/null)" = "$made" ] && return
  cp "guest/$1" results/parts.img
  for part in "${@:2}"; do n=$((n + 1)); dd if="guest/$part" of=results/parts.img bs=1048576 seek=$n conv=notrunc 2> /dev/null; done
  dd if=/dev/zero of=results/parts.img bs=1 count=1 seek=$(((n + 3) * 1048576 - 1)) conv=notrunc 2> /dev/null
  copy "apple/$version/disk.img" results/made.img
  [ -z "${GROW:-}" ] || /usr/bin/perl grow.pl results/made.img "$GROW" || return 1
  UVM_VMM_SYSTEM_ID=$id UVM_VMM_SMC=1 SAY="(sh|bash|root)[^\n]*# \$=d=1;[ -e /dev/disk1s1 ]&&d=0;/sbin/mount -uw /;/bin/cat /dev/disk\$d>/s;exec /bin/sh /s" \
    vm "$name-base" "${MAKING:-240}" '^UVM-BASE made' "${MAKERS:-1}" "${MAKING_MB:-2048}" -s 3,ahci-hd,results/made.img -s 4,ahci-hd,results/parts.img -s 31,lpc -l com1,stdio \
    -f "kcboot,apple/$version/boot.kc,$(cat "apple/$version/boot-uuid"),serial=3 debug=0x8 -v -s"
  rm -f results/parts.img
  grep -q '[0-9] UVM-BASE made' "results/$name-base.txt" && mv results/made.img "apple/$version/$name.img" && echo "$made" > "apple/$version/$name.sum"
}
# What vmm/hostbase/base-spec.sh does to a base of macOS 10.x: our first program is the disk's launchd.
agent_base() { made_base agent install.sh uvm-init lookup uvm-pid1; }
# Apple's recovery with our agent as one more job of its launchd: with what guest/changes-NAME changes besides.
# Apple's cache tool takes its libraries from the lists that packages leave on a full macOS (.bom), and recoveries have none. This is one with the names of the
# disk's programs and libraries, made by the Mac's own mkbom from a small program of ours under each of those names.
files_list() {
  rm -rf results/tree
  ./recovery programs "apple/$version/disk.img" > "apple/$version/programs.txt" && /usr/bin/perl -MFile::Path=make_path -MFile::Copy -MFile::Basename -e '
    my $program = shift; while (<>) { chomp; next unless m{^/(bin|sbin|usr|System)/(?!share/)}; make_path("results/tree" . dirname($_)); copy($program, "results/tree$_"); chmod 0755, "results/tree$_" }' \
    guest/uvm-pid1 "apple/$version/programs.txt" && /usr/bin/mkbom results/tree guest/files.bom
  echo "files.bom: $(wc -l < "apple/$version/programs.txt") names, $(/usr/bin/lsbom -f guest/files.bom | wc -l) files, $(/usr/bin/lsbom --arch x86_64 -f guest/files.bom | wc -l) of them programs, $(wc -c < guest/files.bom) bytes"
  rm -rf results/tree
}
window_base() {
  [ "$1" != cached ] || { sed '$d' guest/changes-small; cat guest/changes-cache; echo return; } > guest/changes-cached
  [ "$1" != cached ] || { [ -s "apple/$version/cached.img" ] && [ -s guest/files.bom ]; } || files_list
  UVM_VMM_CPU_MODEL=906ea made_base "$1" install-window.sh uvm-init uvm-hand "changes-$1" $(case $1 in (small) echo var-in-memory uvm-show ;; (cached) echo var-in-memory uvm-show uvm-stubs files.bom ;; esac)
}

# All of macOS, from Apple's full installer: its files as one archive, which the recovery's own ditto puts on a new disk. At most some 34 GB of room for 10.15.7, 19 GB
# in the end.
full_base() {
  local to=apple/$version/full
  [ -s "$to/boot-uuid" ] && return
  mkdir -p "$to"
  if [ ! -s "$to/files.img" ]; then
    [ "$(df -k . | awk 'END { print int($4 / 1048576) }')" -ge "${ROOM:-52}" ] || { echo "full: less than ${ROOM:-52} GB free"; return 1; }
    ./fetch.sh "$version" "$to/all.pkg" full && ./recovery disk "$to/all.pkg" "$to/esd.img" && rm "$to/all.pkg" && ./recovery file "$to/esd.img" Packages/Core.pkg "$to/core.pkg" && rm "$to/esd.img" &&
      (cd "$to" && xar -xf core.pkg Bom) && ./payload "$to/core.pkg" "$to/files.txt" > "$to/files.part" && rm "$to/core.pkg" &&
      dd if=/dev/zero of="$to/files.part" bs=1 count=1 seek=$((($(wc -c < "$to/files.part") / 1048576 + 1) * 1048576 - 1)) conv=notrunc 2> /dev/null && mv "$to/files.part" "$to/files.img" || return
    echo "full: $(wc -l < "$to/files.txt") files of $version, $(($(wc -c < "$to/files.img") >> 20)) MB"
  fi
  { dd if=guest/install-full.sh bs=1048576 conv=sync; dd if=guest/uvm-init bs=1048576 conv=sync; dd if=guest/uvm-hand bs=1048576 conv=sync; dd if="$to/Bom" bs=1048576 conv=sync; dd if=/dev/zero bs=1048576 count=1; } > results/parts.img 2> /dev/null
  perl -e 'print pack "a446 C8 V2 x48 v", "UVM-BLANK", 0, 254, 255, 255, 0xaf, 254, 255, 255, 2048, 58716160, 0xaa55' > "$to/new.img"
  dd if=/dev/zero of="$to/new.img" bs=1 count=1 seek=30064771071 conv=notrunc 2> /dev/null
  copy "apple/$version/disk.img" results/made.img
  UVM_VMM_SYSTEM_ID=$id UVM_VMM_SMC=1 UVM_VMM_CPU_MODEL=906ea \
    SAY='(sh|bash|root)[^\n]*# $=/sbin/mount -uw /;for d in 0 1 2 3 4;do [ "$(/usr/bin/head -c 9 /dev/disk$d 2>/dev/null|/usr/bin/tail -c 7)" = /bin/sh ]&&/bin/cat /dev/disk$d>/s;done;exec /bin/sh /s' \
    vm "full-$version-base" "${FULL:-2400}" '^UVM-BASE made' 4 6144 -s 3,ahci-hd,results/made.img -s 4,ahci-hd,results/parts.img -s 5,ahci-hd,"$to/files.img" -s 6,ahci-hd,"$to/new.img" \
    -s 31,lpc -l com1,stdio -f "kcboot,apple/$version/boot.kc,$(cat "apple/$version/boot-uuid"),serial=3 debug=0x8 -v -s"
  rm -f results/parts.img results/made.img
  grep -q '[0-9] UVM-BASE made' "results/full-$version-base.txt" && ./recovery system "$to/new.img" "$to" && mv "$to/new.img" "$to/disk.img" && rm "$to/files.img"
}

# A disk that takes a kernel into the VM and one with drivers out of it: a first block with the size, the kernel at 1 MB, the other at 32 MB.
# All of 10.7.5 or 10.8.5: Apple's own installer in the recovery puts the packages of Apple's installer on a new disk. Some 25 GB of room on the way, 12 GB in the end.
old_full_base() {
  local to=apple/$version/full
  [ -s "$to/boot-uuid" ] && return
  mkdir -p "$to"
  if [ ! -s "$to/esd.img" ]; then
    [ "$(df -k . | awk 'END { print int($4 / 1048576) }')" -ge "${ROOM:-41}" ] || { echo "full: less than ${ROOM:-41} GB free"; return 1; }
    ./fetch.sh "$version" "$to/all.pkg" full && ./recovery disk "$to/all.pkg" "$to/esd.part" && rm "$to/all.pkg" && mv "$to/esd.part" "$to/esd.img" || return
  fi
  export UVM_VMM_CPU_MODEL=306a9
  made_base installer install-old.sh desktop.sh || return
  copy "apple/$version/installer.img" results/made.img
  [ -s "$to/new.img" ] || /usr/bin/perl newdisk.pl "$to/new.img" || return
  # Without the keys two of its services crash in a loop, and the last step, bless, never ends.
  UVM_VMM_SMC_KEYS=${KEYS:-$HOME/smc-keys} UVM_VMM_ACPI_PLUGIN=0 UVM_VMM_SYSTEM_ID=$id UVM_VMM_SMC=1 vm "full-$version-base" "${FULL:-2400}" '^UVM-BASE made' 4 4096 -s 3,ahci-hd,results/made.img -s 5,ahci-hd,"$to/esd.img" -s 6,ahci-hd,"$to/new.img" \
    -s 31,lpc -l com1,stdio -f "kcboot,apple/$version/boot.kc,$(cat "apple/$version/boot-uuid"),serial=3 debug=0x8 -v"
  rm -f results/made.img
  grep -q '[0-9] UVM-BASE made' "results/full-$version-base.txt" && ./recovery system "$to/new.img" "$to" && mv "$to/new.img" "$to/disk.img" && rm "$to/esd.img"
}
kernels_disk() {
  printf 'UVM-KERNEL %-500d\n' "$(wc -c < "${SYSTEM:-apple/$version}/kernel")" > results/kernels.img
  dd if="${SYSTEM:-apple/$version}/kernel" of=results/kernels.img bs=1048576 seek=1 conv=notrunc 2> /dev/null
  dd if=/dev/zero of=results/kernels.img bs=1 count=1 seek=$((96 * 1048576 - 1)) conv=notrunc 2> /dev/null
}
kernels_out() {
  dd if=results/kernels.img of=results/packed bs=1048576 skip=32 2> /dev/null
  local to=${SYSTEM:-apple/$version}/linked.kc
  ./recovery kernel results/packed "$to" && echo "linked: linked.kc, $(wc -c < "$to") bytes" || rm -f "$to"
  rm -f results/packed results/kernels.img
}

# What a start with a screen needs besides, OPTIONS for the VMM in screen_options and arguments of the kernel in screen_arguments.
with_screen() { # FOLDER for the pictures
  local keys=${KEYS:-$HOME/smc-keys}
  rm -rf "$1"; mkdir "$1"
  if [ -f "$keys" ]; then export UVM_VMM_SMC_KEYS=$keys; echo "screen: the file with keys is there, $(wc -c < "$keys" | tr -d ' ') bytes, for the case that the Mac gives none"; else echo "screen: no file $keys, the VMM only asks the Mac"; fi
  export UVM_VMM_NVRAM=${SCREEN_NVRAM-prev-lang:kbd=en-US:0} UVM_VMM_ACPI_PLUGIN=${SCREEN_PLUGIN-1} UVM_VMM_CPU_MODEL=906ea
  screen_options=(-s "4,fbuf,w=1280,h=800,dump=$1")
  screen_arguments=${SCREEN_ARGUMENTS-}
}
pictures() { # FOLDER: Apple's sips turns them into PNGs
  unset UVM_VMM_SMC_KEYS UVM_VMM_NVRAM UVM_VMM_ACPI_PLUGIN UVM_VMM_FIXED_ADDRESSES
  local picture
  for picture in "$1"/*.ppm; do sips -s format png "$picture" --out "${picture%.ppm}.png" > /dev/null 2>&1 && rm "$picture"; done
  ls "$1" | tr '\n' ' '; echo
}
with_stacks() { # STEPS PROGRAM:TIMES...: those steps, and what these programs wait for on the console, ten times a second. uvm-stacks lies on a disk of its own, so that a disk that was made before does
  local steps=$1; shift
  dd if=guest/uvm-stacks of=results/stacks.img bs=1048576 conv=sync 2> /dev/null
  { echo 't=/private/var/tmp/st; for d in 0 1 2 3 4 5; do dd if=/dev/rdisk$d bs=1048576 count=1 of=$t 2> /dev/null && grep -q "uvm-stack[s]:" $t && break; done; chmod 755 $t; for p in '"$*"'; do $t ${p%:*} ${p#*:} 100 > /dev/console 2>&1 & done'; cat "guest/$steps"; } > guest/with-stacks
}
what_came() { grep -aE 'applesmc:|DSMOS|panic\(|LCA\+BT|language hint|prev-lang|IOConsoleUsers: time' "$1" | sort -un | cut -c1-160 | head -20; }

# A start of DISK that runs the commands of guest/STEPS. gvproxy is the other end of the network card: its answers come from its own table, and it opens no
# port on the Mac.
agent() { # NAME PROCESSORS MB SECONDS STEPS DISK OPTIONS..., with more for the kernel's command line in ARGUMENTS
  local name=$1 cpus=$2 mb=$3 seconds=$4 steps=$5 disk=$6 net=${TMPDIR:-/tmp} card=() more= switch start n; shift 6
  net=${net%/}/uvm-n
  rm -f "$net" "$net.vm"; rm -rf results/line; ./agent make results/line
  ./gvproxy -config guest/net.yaml -listen-vfkit "unixgram://$net" > "results/$name-net.txt" 2>&1 & switch=$!
  for ((n = 0; n < 50; n++)); do [ -S "$net" ] && { card=(-s "6,virtio-tap,unixgram=$net"); break; }; sleep 0.1; done
  case $version in 10.13*) more=,com.apple.iokit.IOBluetoothFamily,com.apple.driver.ACPI_SMC_PlatformPlugin ;; esac
  [ ${#card[@]} -gt 0 ] || echo "$name: no network, results/$name-net.txt says why"
  UVM_VMM_SYSTEM_ID=$id UVM_VMM_SMC=1 UVM_VMM_NOT_LOADED=com.apple.nke.applicationfirewall$more UVM_VMM_ENGINE_KEPT=results/$version-${SYSTEM:+full-}${KERNEL:-agent}.kept \
    vm "$name" $((seconds + 5)) 'Darwin Kernel Version' "$cpus" "$mb" -W -s "3,${DISK:-ahci-hd},$disk" -s "5,${DISK:-ahci-hd},results/line/line.img" ${card[@]+"${card[@]}"} "$@" -s 31,lpc -l com1,stdio \
    -f "kcboot,${SYSTEM:-apple/$version}/${KERNEL:-boot}.kc,$(cat "${SYSTEM:-apple/$version}/boot-uuid"),serial=3 debug=0x8 keepsyms=1 uvm.line=disk${ARGUMENTS:+ $ARGUMENTS}" > /dev/null & start=$!
  ./agent run results/line "$seconds" "guest/$steps" > "results/$name-steps.txt" 2>&1
  wait $start
  kill $switch 2> /dev/null; wait $switch 2> /dev/null
  rm -rf "$net" "$net.vm" results/line
  grep -v 'DNS servers' "results/$name-net.txt" > results/net.new; mv results/net.new "results/$name-net.txt"
  echo "$name, $cpus processors: $(awk '/ AGENT there/ { a = $1 } / STATUS / && !b { b = $1 } / AGENT stops/ { c = $1 } END { print "agent after " a " ms, first command answered after " b ", stop asked at " c }' "results/$name-steps.txt"), $(tail -1 "results/$name-steps.txt"), $(tail -1 "results/$name.txt")"
  grep -h 'panic(cpu' "results/$name.txt"
  tail -1 "results/$name-steps.txt" | grep -q '^AGENT-END 0 '
}

# The same build with the same tools on the Mac itself: under Rosetta, then as they are.
build_here() {
  local t=$PWD/apple/tools/Library/Developer/CommandLineTools arch n
  [ -x "$t/usr/bin/clang" ] || return
  for arch in x86_64 arm64; do
    for n in hello:hello:1 hello:hello:2 all:one:1 all:four:4 all:more:4; do
      rm -rf "results/here/$arch/${n//:/-}"
      TIMEFORMAT="HERE $arch ${n%%:*} with ${n##*:}: %R s"
      time arch -$arch "$t/usr/bin/make" -s -C guest/uvm-src -j"${n##*:}" "${n%%:*}" OUT="$PWD/results/here/$arch/${n//:/-}" T="$t"
    done
  done 2>&1 | tee results/build-here.txt
  rm -rf results/here
}

copy() { cp -c "$1" "$2" 2> /dev/null || cp "$1" "$2"; }

# Apple's command line tools as a disk with a volume "tools", made by the guest from the archives in Apple's two packages. Left out: what isn't for C.
tools_disk() {
  [ -s apple/tools-volume.img ] && return
  rm -f apple/tools.img
  local f
  mkdir -p apple/packages
  ./tools.sh apple/packages || return
  ./payload apple/packages/CLTools_Executables.pkg results/tools-programs.txt '*/PrivateFrameworks/*' '*/usr/bin/swift*' '*/sourcekit*' '*/libclang.dylib' '*/clangd' '*/Frameworks/Python3*' '*/usr/lib/swift*' '*/share/*' > results/tools-1.img &&
    ./payload apple/packages/CLTools_macOSNMOS_SDK.pkg results/tools-sdk.txt '*.swiftmodule*' '*.swiftinterface' '*/share/*' > results/tools-2.img &&
    (cd guest && find uvm-src | cpio -o -H odc 2> /dev/null) > results/tools-3.img || return
  for f in results/tools-[123].img; do dd if=/dev/zero of="$f" bs=1 count=1 seek=$((($(wc -c < "$f") / 1048576 + 1) * 1048576 - 1)) conv=notrunc 2> /dev/null; done
  perl -e 'print pack "a446 C8 V2 x48 v", "UVM-BLANK", 0, 254, 255, 255, 0xaf, 254, 255, 255, 2048, 6289408, 0xaa55' > results/tools.img
  dd if=/dev/zero of=results/tools.img bs=1 count=1 seek=3221225471 conv=notrunc 2> /dev/null
  mkdir -p apple/tools && (cd apple/tools && cpio -idm --quiet < ../../results/tools-1.img && cpio -idm --quiet < ../../results/tools-2.img)
  copy "apple/$version/agent.img" results/agent.img
  agent tools 4 2048 "${TOOLS:-300}" tools results/agent.img -s 4,ahci-hd,results/tools-1.img -s 8,ahci-hd,results/tools-2.img -s 9,ahci-hd,results/tools-3.img -s 10,ahci-hd,results/tools.img &&
    grep -q ' TOOLS-MADE' results/tools-steps.txt && mv results/tools.img apple/tools-volume.img
  f=$?
  rm -f results/agent.img results/tools.img results/tools-[123].img; return $f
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
        rm -f results/$k.kept*
        for ((n = 0; n <= starts; n++)); do UVM_VMM_ENGINE_KEPT=results/$k.kept xnu $k 1 kept-$n; done
      done ;;
    several) for ((n = 1; n <= starts; n++)); do xnu mavericks 4 $n; xnu sequoia 4 $n; done ;;
    apple)
      base || continue
      # The kernel's drivers choose by the processor's model, so the first one with which it gets to the shell is taken: Coffee Lake, Ivy Bridge, Penryn.
      case $version in 10.9.* | 10.1[0-2].*) models=${MODELS:-306a9 10677} ;; *) models=${MODELS:-906ea 306a9 10677} ;; esac
      for UVM_VMM_CPU_MODEL in $models; do
        export UVM_VMM_CPU_MODEL
        rm -f "results/apple-$version.kept"*
        UVM_VMM_ENGINE_KEPT=results/apple-$version.kept apple "apple-$version-$UVM_VMM_CPU_MODEL" 1 '-v -s'
        tail -1 "results/apple-$version-$UVM_VMM_CPU_MODEL.txt" | grep -q ' ms' && break
      done
      tail -1 "results/apple-$version-$UVM_VMM_CPU_MODEL.txt" | grep -q ' ms' || { echo "apple: $version doesn't start"; continue; }
      UVM_VMM_ENGINE_KEPT=results/apple-$version.kept apple "apple-$version-again" 1 '-v -s'
      UVM_VMM_ENGINE_TALLY=results/where-apple-tally.txt apple "apple-$version-where" 1 '-v -s'
      apple "apple-$version-several" 4 '-v -s' ;;
    old)
      for version in ${OLD:-10.12.6 10.11.6 10.10.5 10.9.5}; do
        VERSION=$version base || continue
        for UVM_VMM_CPU_MODEL in ${MODELS:-306a9 10677}; do
          export UVM_VMM_CPU_MODEL
          apple "old-$version-$UVM_VMM_CPU_MODEL" 1 "-v -s${IO:+ io=$IO}"
          grep -a -A8 '[0-9] UVM-FIRST' "results/old-$version-$UVM_VMM_CPU_MODEL.txt" | grep -a 'Product\|Build' && break
          grep -a -m1 'panic(' "results/old-$version-$UVM_VMM_CPU_MODEL.txt" | cut -c1-200
        done
      done
      unset version ;;
    speed)
      base || continue
      { cat speed.x86_64; head -c 131072 /dev/zero; } | head -c 131072 > results/speed.img
      ./speed.arm64 5 > results/speed-mac.txt
      ./speed.x86_64 5 > results/speed-rosetta.txt
      for model in 306a9 906ea; do UVM_VMM_CPU_MODEL=$model speed "speed-vm-$model" 5 ""; done
      for job in ${JOBS:-none $(awk '{ print $2 }' results/speed-mac.txt)}; do
        UVM_VMM_CPU_MODEL=906ea UVM_VMM_ENGINE_TALLY=results/speed-tally-$job.txt speed "speed-where-$job" 3 "$job"
      done
      awk 'BEGIN { print "best of 5, ns a step      Mac   Rosetta  VM, SSE  VM, AVX  VM/Rosetta" } / *SPEED [a-z]+ / { sub(/.*SPEED /, ""); v[$1, FILENAME] = $2; if (!($1 in seen)) { seen[$1]; name[++n] = $1 } }
        END { for (i = 1; i <= n; i++) { j = name[i]; r = v[j, ARGV[2]]; a = v[j, ARGV[4]]; printf "%-16s %12.2f %9.2f %8.2f %8.2f %8.2f\n", j, v[j, ARGV[1]], r, v[j, ARGV[3]], a, r ? a / r : 0 } }' \
        results/speed-mac.txt results/speed-rosetta.txt results/speed-vm-306a9.txt results/speed-vm-906ea.txt | tee results/speed.txt ;;
    gaps)
      # The jobs that are slower than under Rosetta, for some seconds each, with the place of the processor 500 times a second and the engine's counts.
      base || continue
      { cat speed.x86_64; head -c 131072 /dev/zero; } | head -c 131072 > results/speed.img
      for job in pages-100 syscalls-60 forks-8 programs-5 sorting-20; do
        UVM_VMM_CPU_MODEL=906ea UVM_VMM_ENGINE_PROFILE=results/gap-${job%-*}-profile.txt UVM_VMM_ENGINE_TALLY=results/gap-${job%-*}-tally.txt speed "gap-${job%-*}" "${job#*-}" "${job%-*}"
        grep -h 'SPEED ' "results/gap-${job%-*}.txt"
      done ;;
    fixed)
      base || continue
      { cat starts.x86_64; head -c 131072 /dev/zero; } | head -c 131072 > results/speed.img
      ./starts.arm64 5 programs fixed > results/fixed-mac.txt
      ./starts.x86_64 5 programs fixed > results/fixed-rosetta.txt
      export UVM_VMM_CPU_MODEL=906ea
      speed fixed-vm 5 "programs fixed"
      UVM_VMM_ENGINE_TALLY=results/fixed-tally.txt speed fixed-where 3 fixed
      for f in mac rosetta vm; do sed -n "s/.*SPEED \([a-z]* [0-9.]* [0-9.]*\)$/$f \1/p" results/fixed-$f.txt; done | tee results/fixed.txt ;;
    agent)
      base || continue
      export UVM_VMM_CPU_MODEL=906ea
      rm -f results/$version-agent.kept*
      agent_base || { echo "agent: no base, $(tail -1 results/agent-base.txt)"; continue; }
      copy "apple/$version/agent.img" results/agent.img
      n=0; for cpus in 1 1 4 4; do n=$((n + 1)); agent "agent-$n" $cpus 2048 55 steps results/agent.img; done
      rm -f results/agent.img
      grep -h KEPT results/agent-[1-4]-steps.txt | grep -v '\$' ;;
    build)
      base && agent_base || { echo "build: no base"; continue; }
      export UVM_VMM_CPU_MODEL=906ea
      tools_disk || echo "build: no tools for the VM"
      build_here
      [ -s apple/tools-volume.img ] || continue
      for n in ${BUILDS:-random again fixed}; do
        copy "apple/$version/agent.img" results/agent.img; copy apple/tools-volume.img results/tools.img
        ARGUMENTS=$([[ $n = random || $n = again ]] || echo uvm.aslr=0) UVM_VMM_ENGINE_TALLY=results/build-$n-tally.txt agent "build-$n" 4 4096 "${BUILD:-300}" build results/agent.img -s 8,ahci-hd,results/tools.img
        rm -f results/agent.img results/tools.img
        grep -hE 'hello from|BUILT|SPEED|TIME' "results/build-$n-steps.txt" | grep -v '\$'
      done ;;
    screen | old-screen)
      for version in $([ $step = screen ] && echo "${VERSION:-10.15.7}" || echo "${OLD:-10.12.6 10.11.6 10.10.5 10.9.5}"); do
        VERSION=$version base || continue
        name=$step; [ $step = screen ] || name=old-screen-$version
        copy "apple/$version/disk.img" results/apple.img
        with_screen results/$name
        [ $step = screen ] || export UVM_VMM_CPU_MODEL=306a9 UVM_VMM_ACPI_PLUGIN=${SCREEN_PLUGIN-0}
        UVM_VMM_ENGINE_TALLY=results/$name-tally.txt UVM_VMM_SYSTEM_ID=$id UVM_VMM_SMC=1 vm "$name" "${SCREEN:-$([ $step = screen ] && echo 100 || echo 150)}" 'fbuf: picture changed' 4 4096 \
          -s 3,ahci-hd,results/apple.img "${screen_options[@]}" -s 31,lpc -l com1,stdio -f "kcboot,apple/$version/boot.kc,$(cat "apple/$version/boot-uuid"),serial=3 debug=0x8 $screen_arguments"
        rm -f results/apple.img
        what_came results/$name.txt
        pictures results/$name
      done
      unset version ;;
    old-terminal | old-cached)
      for version in ${OLD:-10.12.6 10.11.6 10.10.5 10.9.5 10.8.5 10.7.5}; do
        export UVM_VMM_CPU_MODEL=306a9
        : > guest/none
        disk=terminal; [ $step = old-terminal ] || { disk=old-cached; export GROW=1024 MAKING=900 MAKERS=4 MAKING_MB=4096; }
        VERSION=$version base && { [ $step = old-terminal ] || ./recovery programs "apple/$version/disk.img" | grep -E '^/(bin|sbin|usr|System|Applications)/' | grep -v '/share/\|/Extensions/\|/introspection/\|\.mono\.dylib$' > guest/programs.txt; } &&
          made_base $disk old-terminal.sh var-in-memory $([ $step = old-terminal ] && echo none || echo programs.txt; [ $step$version = old-cached10.12.6 ] && echo uvm-stubs || echo none; [ -z "${STACKS:-}" ] && echo none || echo uvm-stacks; echo uvm-no-sound; echo uvm-show)
        there=$?; unset GROW MAKING MAKERS MAKING_MB; rm -f guest/programs.txt
        cp results/$disk-base.txt "results/$step-$version-base.txt" 2> /dev/null
        [ $there = 0 ] || { echo "$step: no base of $version, $(tail -1 results/$disk-base.txt)"; continue; }
        copy "apple/$version/$disk.img" results/window.img
        for n in $(seq "${QUICK:-3}"); do
          name=$step-$version-$n KERNEL=boot disks=()
          # The first start makes a kernel file with the drivers that it has loaded, for the others.
          if [ $n = 1 ]; then kernels_disk; disks=(-s 8,ahci-hd,results/kernels.img); elif [ -z "${UNLINKED:-}" ] && [ -s "apple/$version/linked.kc" ]; then KERNEL=linked; fi
          with_screen results/$name
          export UVM_VMM_CPU_MODEL=306a9 UVM_VMM_ACPI_PLUGIN=${SCREEN_PLUGIN-0} UVM_VMM_FIXED_ADDRESSES=${FIXED-1}
          UVM_VMM_ENGINE_KEPT=results/terminal-$version-$KERNEL.kept UVM_VMM_ENGINE_TALLY=results/$name-tally.txt UVM_VMM_SYSTEM_ID=$id UVM_VMM_SMC=1 vm "$name" "$([ $n = 1 ] && echo 300 || echo "${SCREEN:-90}")" 'UVM-SHELL in Terminal' 4 4096 \
            -s 3,ahci-hd,results/window.img "${screen_options[@]}" ${disks[@]+"${disks[@]}"} -s 31,lpc -l com1,stdio -f "kcboot,apple/$version/$KERNEL.kc,$(cat "apple/$version/boot-uuid"),serial=3 debug=0x8 $screen_arguments"
          [ $n != 1 ] || { rm -f "apple/$version/linked.kc"; kernels_out; }
          what_came results/$name.txt
          echo "$name: kernel $KERNEL, $(grep -a -m1 'UVM-WINDOWS can' results/$name.txt | awk '{print $1}') ms to the window server, $(grep -a -m1 'UVM-SHELL in' results/$name.txt | awk '{print $1}') ms to the shell in Terminal"
          pictures results/$name
        done
        rm -f results/window.img results/terminal-$version-*.kept*
      done
      unset KERNEL
      unset version ;;
    snow)
      # 10.6.8's kernel out of Apple's update, 337 MB once, without a driver, up to our own first program.
      k=apple/10.6.8
      if [ ! -s $k/kernel ]; then
        mkdir -p $k/new && ./fetch.sh 10.6.8-update $k/new/update.pkg && (cd $k/new && /usr/bin/xar -xf update.pkg Payload && /usr/bin/gunzip -c < Payload | /usr/bin/cpio -i --quiet ./mach_kernel) &&
          perl -e 'open my $f, "<:raw", $ARGV[0] or die; read $f, my $h, 4096; my ($magic, $n) = unpack "N N", $h; $magic == 0xcafebabe or die "one kind of processor only\n";
            for my $i (0 .. $n - 1) { my ($kind, undef, $at, $size) = unpack "x" . (8 + 20 * $i) . " N4", $h; next if $kind != 0x1000007; seek $f, $at, 0; read $f, my $k, $size; print $k }' $k/new/mach_kernel > $k/kernel
        rm -rf $k/new
      fi
      [ -s $k/kernel ] || { echo "snow: no kernel"; continue; }
      for cpus in 1 4; do
        for n in 1 2 3; do
          UVM_VMM_CPU_MODEL=206a7 UVM_VMM_RAMDISK=init vm "snow-$cpus-$n" 30 'UVM-INIT done' $cpus 1024 -s 31,lpc -l com1,stdio -f "kcboot,$k/kernel,$uuid,serial=3 debug=0x8 -v rd=md0"
        done
      done ;;
    old-full)
      for version in ${OLD:-10.8.5 10.7.5}; do
        VERSION=$version base && old_full_base || { echo "old-full: no system of $version, $(tail -1 "results/full-$version-base.txt" 2> /dev/null)"; continue; }
        copy "apple/$version/full/disk.img" results/window.img
        for n in 1 2 3 4; do
          name=full-$version-$n
          with_screen results/$name
          export UVM_VMM_CPU_MODEL=306a9 UVM_VMM_ACPI_PLUGIN=${SCREEN_PLUGIN-0} UVM_VMM_FIXED_ADDRESSES=${FIXED-1}
          UVM_VMM_ENGINE_KEPT=results/full-$version.kept UVM_VMM_ENGINE_TALLY=results/$name-tally.txt UVM_VMM_SYSTEM_ID=$id UVM_VMM_SMC=1 vm "$name" "${WINDOW:-300}" 'UVM-FIRST' 4 4096 \
            -s 3,ahci-hd,results/window.img "${screen_options[@]}" -s 31,lpc -l com1,stdio \
            -f "kcboot,apple/$version/full/boot.kc,$(cat "apple/$version/full/boot-uuid"),serial=3 debug=0x8 $screen_arguments"
          what_came results/$name.txt
          echo "$name:$(grep -aoE '^ *[0-9]+ UVM-(FIRST|USER made|DOCK there|SHELL in Terminal|END)' results/$name.txt | awk '{ t = $1; $1 = ""; printf "%s %d ms;", $0, t }')"
          pictures results/$name
        done
        rm -f results/window.img results/full-$version.kept*
      done
      unset version ;;
    full)
      base && full_base || { echo "full: no system, $(tail -1 "results/full-$version-base.txt" 2> /dev/null)"; continue; }
      SYSTEM=apple/$version/full
      copy "$SYSTEM/disk.img" results/window.img
      kernels_disk
      # The first start makes the user, and a kernel file with the drivers that are loaded by then, for starts 2 to 4. Start 2 keeps its translations for
      # 3 and 4, and 4 has eight processors. Start 5 has Apple's kernel file again.
      # STARTS="1 2 6": 6 is as 3, and says 500 times a second where each processor is. 7 and 8 are 3 and 4 with
      # the disks behind Apple's virtio driver, which stops the VM twice for a request where the AHCI driver does some 16 times. "less" switches off, by launchd's own
      # list, what serves Apple Accounts, phones, Siri, search and statistics (guest/full-less), "fast" is as 3 without them, "fast8" as 4; put them last, as the disk stays so. "early" and "early8" are 3 and 4 with Terminal asked for from the first moment on and not after the Dock.
      for n in ${STARTS:-1 2 3 4 5}; do
        name=full-$version-$n KERNEL= disks=() steps_file=full cpus=4
        case $n in 1) steps_file=full-first disks=(-s 8,ahci-hd,results/kernels.img) ;; [2346789] | less | fast | fast8 | early | early8) [ $n != less ] || steps_file=full-less; case $n in early*) steps_file=full-early; sed 2d guest/full > guest/full-early ;; esac; [ ! -s "$SYSTEM/linked.kc" ] || KERNEL=linked ;; esac
        [[ $n != 4 && $n != *8 ]] || cpus=8
        [[ $n != [789] ]] || export DISK=virtio-blk
        [ $n != 6 ] || export UVM_VMM_ENGINE_PROFILE=results/$name-profile.txt
        [ -z "${STACKS:-}" ] || { with_stacks $steps_file loginwindow:60 Terminal:60; steps_file=with-stacks; disks+=(-s 9,ahci-hd,results/stacks.img); }
        with_screen "results/$name"
        export UVM_VMM_FIXED_ADDRESSES=${FIXED-1}
        ARGUMENTS=$screen_arguments UVM_VMM_ENGINE_TALLY=results/$name-tally.txt agent "$name" $cpus 4096 "${WINDOW:-400}" $steps_file results/window.img "${screen_options[@]}" ${disks[@]+"${disks[@]}"}
        unset UVM_VMM_ENGINE_PROFILE DISK
        [ $n != 1 ] || kernels_out
        what_came "results/$name.txt"
        echo "$name: kernel ${KERNEL:-of Apple}, $(grep -a -o 'engine: [0-9]* blocks.*' "results/$name.txt" | tail -1)"
        grep -v '\$' "results/$name-steps.txt" | head -60
        pictures "results/$name"
      done
      unset KERNEL
      unset SYSTEM
      rm -f results/window.img ;;
    full-build)
      # build once more in all of macOS, which has a cache of its libraries: with addresses drawn for each process, once for each start of the VM, and fixed.
      base && full_base && agent_base && tools_disk || { echo "full-build: no system or no tools"; continue; }
      { echo 'sleep "$([ -e /private/var/tmp/src ] && echo 1 || echo 90)"'; cat guest/build; } > guest/build-full
      for n in ${BUILDS:-random again once fixed}; do
        copy "apple/$version/full/disk.img" results/window.img; copy apple/tools-volume.img results/tools.img; [ $n = again ] || rm -f "results/$version-full-agent.kept"*
        with_screen "results/full-build-$n"
        case $n in random | again) unset UVM_VMM_FIXED_ADDRESSES ;; once) export UVM_VMM_FIXED_ADDRESSES=start ;; fixed) export UVM_VMM_FIXED_ADDRESSES=1 ;; esac
        SYSTEM=apple/$version/full ARGUMENTS=$screen_arguments UVM_VMM_ENGINE_TALLY=results/full-build-$n-tally.txt agent "full-build-$n" 4 4096 "${BUILD:-300}" build-full results/window.img "${screen_options[@]}" -s 8,ahci-hd,results/tools.img
        rm -f results/window.img results/tools.img
        grep -a 'kcboot: programs' "results/full-build-$n.txt"
        grep -hE 'hello from|BUILT|SPEED|TIME' "results/full-build-$n-steps.txt" | grep -v '\$'
      done ;;
    window | alone | quick | small | cached | linked)
      changes=$step
      [ $step != linked ] || { [ -s "apple/${VERSION:-10.15.7}/cached.img" ] && changes=cached || changes=small; }
      [ $changes != cached ] || export MAKING=1200 MAKERS=4 MAKING_MB=6144
      base && window_base $changes || { echo "$step: no base, $(tail -1 results/$changes-base.txt)"; continue; }
      unset MAKING MAKERS MAKING_MB; tag=; [ "$version" = 10.15.7 ] || tag=-$version
      copy "apple/$version/$changes.img" results/window.img
      # quick, small, cached and linked start more than once from the same disk, with what the starts before have left on it.
      case $step in quick | small | cached) turns=$(seq "${QUICK:-3}") ;; linked) turns="1 2 3 4 5 6"; kernels_disk ;; *) turns=0 ;; esac
      for n in $turns; do
        name=$step$tag steps_file=${changes/cached/small} disks=() KERNEL=; [ "$n" = 0 ] || name=$step$tag-$n
        case $step-$n in
          linked-1) steps_file=linked-first disks=(-s 8,ahci-hd,results/kernels.img) ;;
          linked-[2-6]) KERNEL=linked ;;
        esac
        [ -z "$KERNEL" ] || [ -s "apple/$version/$KERNEL.kc" ] || { echo "$name: no $KERNEL.kc"; continue; }
        with_screen results/$name
        [ "$n" = 0 ] || export UVM_VMM_FIXED_ADDRESSES=${FIXED-1}
        [ -z "${STACKS:-}" ] || { with_stacks $steps_file Terminal:60 fontd:60 WindowServer:30; steps_file=with-stacks; disks+=(-s 9,ahci-hd,results/stacks.img); }
        ARGUMENTS=$screen_arguments UVM_VMM_ENGINE_TALLY=results/$name-tally.txt agent $name 4 4096 "${WINDOW:-240}" $steps_file results/window.img "${screen_options[@]}" ${disks[@]+"${disks[@]}"}
        [ $step-$n != linked-1 ] || kernels_out
        what_came results/$name.txt
        [ "$n" -gt 1 ] && [ $step != linked ] || grep -v '\$' results/$name-steps.txt | head -120
        echo "$name: $(grep -h ' there after ' results/$name-steps.txt | grep -v '\$' | awk '{ t = $1; $1 = ""; printf "%s, %d ms from the start;", $0, t }')"
        pictures results/$name
      done
      unset KERNEL
      rm -f results/window.img results/$version-linked.kept* ;;
    *) echo "no such step: $step" ;;
  esac
done
echo "== done"
