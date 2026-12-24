# What the time to make recovery's HFS+ disk goes into. No VM. Each copy starts from a fresh mount and gets at most 100 s.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; build || exit 1
hostfs=$H/build/hostfs mnt=$PWD/speed; mkdir -p "$mnt"
( time "$B/get-basesystem.sh" ) 2>&1 | grep "image\|real"
attach() { # raw or dmg
  sudo umount "$mnt" 2> /dev/null; [ -n "${dev:-}" ] && hdiutil detach "$dev" > /dev/null
  if [ "$1" = raw ]; then dev=$(hdiutil attach -nobrowse -noverify -nomount -readonly -imagekey diskimage-class=CRawDiskImage BaseSystem.cdr | awk 'NR==1 {print $1}')
  else dev=$(hdiutil attach -nobrowse -noverify -nomount -readonly "$1" | awk 'NR==1 {print $1}'); fi
  vol=$(python3 "$W/vmm/recovery/volumes.py" "$dev" | awk -F'\t' '$2 != "Preboot" {print $1; exit}'); sudo mount -t apfs -o rdonly,nobrowse "/dev/$vol" "$mnt"
}
try() { # NAME SOURCE COPIERS [SUMS]
  attach "$2"; rm -f speed.img*
  sudo env HOSTFS_COPIERS="$3" perl -e 'alarm shift; exec @ARGV' 100 "$hostfs" copy speed.map speed.img ${4:+speed.sums} & local pid=$! t0; t0=$(now)
  sleep 8; if [ -n "$(pgrep -x hostfs)" ]; then
    { sudo sample "$(pgrep -x hostfs)" 2 -mayDie; for p in $(pgrep diskimages-helper) $(pgrep diskimagesiod); do sudo sample "$p" 2 -mayDie; done; } > "log/sample-$1.txt" 2>&1; fi
  wait $pid; local rc=$?; echo "SPEED $1: $(echo "$(now) - $t0" | bc | cut -c1-5) s, exit $rc, $(sudo stat -f %b speed.img* | awk '{print int($1 / 2048)}') MB written"
}
attach raw; sudo env ROOT="$mnt" GUEST="$W/vmm/guest/build" "$H/base-spec.sh" recovery > speed.spec
for i in 1 2; do ( time sudo "$hostfs" map speed.spec speed.map ) 2>&1 | grep -o '"files": [0-9]*\|real.*'; done
try one-sums raw 1 sums; try one raw 1; try one-again raw 1; try two raw 2; try four raw 4; try eight raw 8
rec=$(diskutil list | awk '/Recovery/ {print $NF; exit}'); sudo perl -e 'alarm shift; exec @ARGV' 60 diskutil mount readOnly "$rec"
dmg=$(sudo find "$(diskutil info "$rec" | awk -F': *' '/Mount Point/ {print $2}')" -maxdepth 3 -name BaseSystem.dmg | head -1); sudo cp "$dmg" speed.dmg; sudo chown "$USER" speed.dmg; sudo diskutil unmount "$rec"
try dmg-one speed.dmg 1 sums; try dmg-four speed.dmg 4 sums
sudo umount "$mnt"; hdiutil detach "$dev" > /dev/null; sudo rm -f speed.img* speed.dmg speed.map speed.sums
