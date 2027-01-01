# functions.sh: what run.sh and ../tests/tests.sh do with a version of macOS, in the folder with our programs: get it, make its disk, start it. Needs uuid and id, the VM's own numbers.
vm() { # NAME SECONDS TEXT PROCESSORS MB OPTIONS...
  local name=$1 seconds=$2 text=$3 cpus=$4 mb=$5; shift 5
  "${TS:-./ts}" "$seconds" "$text" "${VMM:-./uvm-vmm-core}" -A -H -P -u -w -U "$uuid" -c "$cpus" -m "${mb}M" -s 0:0,hostbridge "$@" > "results/$name.txt"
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
  case $version in 10.13.[23]*) more+=,com.apple.driver.pmtelemetry ;; esac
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
