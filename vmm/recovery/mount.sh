# shellcheck shell=bash
# Sourced. mount_volume OPTIONS VOLUME FOLDER mounts an APFS volume, a second time if nothing is there after the first, and ends the script if that doesn't help either.
# mount can report success with nothing mounted: a GitHub Mac went on that way until ditto found no files (run 51827648494).
mount_volume() {
  local try
  [ -n "$2" ] || { echo "${0##*/}: the disk image has no volume for $3" >&2; exit 1; }
  for try in 1 2; do
    sudo mount -t apfs -o "$1" "/dev/$2" "$3" || true
    [ "$(stat -f %d "$3")" = "$(stat -f %d "$3/..")" ] || return 0
    [ "$try" = 2 ] || { sudo diskutil unmount force "$2" > /dev/null 2>&1 || true; sleep 2; }
  done
  echo "${0##*/}: /dev/$2 could not be mounted on $3, tried twice" >&2
  exit 1
}
