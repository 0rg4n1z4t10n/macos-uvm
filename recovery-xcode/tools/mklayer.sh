#!/bin/bash
# mklayer.sh LAYER: what `uvm build` would do with layers/LAYER/uvm.yaml if it had the `offline` step of layers.md: run the
# step, make the disks its plan names, and write layers/LAYER.vm (BASE, DISKS, MEM, CPUS, and RUN, its `run` steps) for trylayers.sh, which starts the VM for those. Runs in
# $OUT after recovery.sh.
# Layers share disks: one that is there and whose files haven't changed is used again.
# COPY="NAME...": also fill those disks' contents in (disks/ID/disk.img, or NAME.img for a device), for a private registry.
set -euo pipefail
. "$(dirname "$0")/spec.sh"
layer=$1 yaml=$T/../layers/$1/uvm.yaml out=$PWD/layers/$1 hostfs=${HOSTFS:-$VMM/hostbase/build/hostfs}
mkdir -p "$out" disks
steps() { # the settings and the offline steps, as shell
  ruby -ryaml -rshellwords -e '
    m = YAML.load_file(ARGV[0]); dir = File.dirname(File.expand_path(ARGV[0]))
    puts "MEM=#{m["memory"].to_s.sub(/i?B\z/, "")} CPUS=#{m["cpus"]}"
    runs, steps = m["provision"].partition { |s| s.key?("run") }
    puts "RUN=#{runs.map { |s| s["run"] }.join("; ").shellescape}"
    steps.each do |s|
      s.key?("offline") or abort "mklayer.sh: only offline steps, then run"
      env = (m["env"] || {}).merge(s["env"] || {}).map { |k, v| "#{k}=#{v}".shellescape }.join(" ")
      puts "env #{env} #{File.expand_path(s["offline"], dir).shellescape}"
    end' "$yaml"
}
make() { # NAME SPEC: sets DISK. Files made in $out are copied beside the disk, so that the next build can replace them.
  local id own p t=$SECONDS; id=$(sudo python3 "$T/diskid.py" "$2" "$out")
  DISK=disks/$1-$id own=$PWD/disks/$1-$id.files
  if [ ! -f "$DISK/disk.map" ]; then
    rm -rf "$DISK.new"; sudo rm -rf "$own"; mkdir -p "$DISK.new" "$own"
    awk -F'\t' -v out="$out/" '$1 ~ /^(file|tree)$/ && index($2, out) == 1 {print $2}' "$2" | sort -u | while IFS= read -r p; do
      mkdir -p "$own$(dirname "${p#"$out"}")"; sudo cp -Rp "$p" "$own${p#"$out"}"
    done
    sed "s|$out/|$own/|" "$2" > "$DISK.new/spec"; finish_map "$DISK"
    echo "$DISK in $((SECONDS - t)) s: $(cat "$DISK/disk.json")"
  fi
  case " ${COPY:-} " in *" $1 "*)
    [ -f "$DISK/disk.img" ] || { t=$SECONDS; sudo "$hostfs" copy "$DISK/disk.map" "$DISK/disk.img"; echo "$DISK/disk.img copied in $((SECONDS - t)) s"; } ;; esac
}
export UVM_OUT=$out UVM_ROOT=$PWD/mnt UVM_VMM=$VMM
todo=$(steps); eval "$todo"
extra='' BASE='' DISKS='' work=''
while IFS=$'\t' read -r what name path; do case $what in
  base) extra=$name ;;
  map) make "$name" "$path"; DISKS="$DISKS $DISK/disk.map:ro" ;;
  device)
    DISKS="$DISKS $path:ro"
    case " ${COPY:-} " in *" $name "*) sudo dd if="$path" of="disks/$name.img" bs=4194304 ;; esac ;;
  work) work=$path ;;
  *) echo "mklayer.sh: $what in $out/plan?" >&2; exit 64 ;;
esac; done < "$out/plan"
[ -n "$extra" ] || { extra=$out/base.extra; line link /uvm Volumes/uvmwork > "$extra"; }
ROOT=$PWD/mnt EXTRA=$extra WORK=$out/base-files "$VMM/hostbase/base-spec.sh" recovery > "$out/base.spec"
make base "$out/base.spec"; BASE=$DISK
if [ -z "$work" ]; then
  work=disks/uvmwork.img
  [ -f "$work" ] || { e=$(mktemp -d); hdiutil create -quiet -fs JHFS+ -volname uvmwork -size 8g -layout GPTSPUD -format UDTO -srcfolder "$e" disks/uvmwork; rmdir "$e"; mv disks/uvmwork.cdr "$work"; }
fi
printf '%s=%q\n' BASE "$BASE" DISKS "${DISKS# }" WORK "$work" MEM "$MEM" CPUS "$CPUS" RUN "$RUN" > "$out.vm"
cat "$out.vm"
