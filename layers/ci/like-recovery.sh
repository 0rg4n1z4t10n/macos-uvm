#!/bin/bash
# like-recovery.sh SCRIPT [COMMAND...]: on Linux, runs SCRIPT with what Apple's recovery has for scripts: bash 3.2, and on PATH only the commands that
# recovery has, those of our basics layer and the COMMANDs given. Finds what a Mac session would otherwise be spent on.
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd) t=${RUNNER_TEMP:-/tmp}
script=$1; shift
if [ ! -x "$t/bash32/bash" ]; then
  mkdir -p "$t/bash32"
  for m in ftp.gnu.org mirrors.kernel.org; do curl -fsSL --connect-timeout 20 -o "$t/bash32.tar.gz" https://$m/gnu/bash/bash-3.2.57.tar.gz && break; done; cat "$t/bash32.tar.gz" | tar -xz -C "$t/bash32" --strip-components 1
  (cd "$t/bash32" && CC='gcc -std=gnu89 -w -fcommon' CFLAGS=-O1 ./configure --without-bash-malloc && make) > "$t/bash32.log" 2>&1 || { grep -i -B2 "error" "$t/bash32.log" | tail -30; exit 1; }
fi
bin=$(mktemp -d "$t/bin.XXXX")
PATH=$PATH:/usr/sbin:/sbin
for c in $(sed -n 's/^+//p' "$here/base/24H241-commands.txt") $(sed -n 's/^# \(.*\): what workflow.*/\1/p' "$here/basics/uvm.yaml" | tr -d ',' | sed 's/ and / /') sha256sum gunzip unxz "$@"; do
  p=$(type -P "$c") && ln -sf "$p" "$bin/$c"
done
rm -f "$bin/stat" "$bin/bash" "$bin/sh"
printf '#!/bin/sh\n[ "$1 $2" = "-f %%Y" ] && exec /usr/bin/readlink "$3"\necho "stat: only -f %%Y here" >&2; exit 1\n' > "$bin/stat"; chmod 755 "$bin/stat"
cp "$t/bash32/bash" "$bin/bash" && ln -s bash "$bin/sh" && sudo mount --bind "$bin/bash" /usr/bin/bash || exit 1
case $(/bin/bash -c 'echo $BASH_VERSION') in 3.2.*) echo "bash $(/bin/bash -c 'echo $BASH_VERSION')" ;; *) echo "not bash 3.2"; sudo umount /usr/bin/bash; exit 1 ;; esac
for f in "$here"/*/*.sh "$here"/*/bin/*; do [ "$(head -c 11 "$f")" != '#!/bin/bash' ] || /bin/bash -n "$f" || echo "FAIL $f isn't good for bash 3.2"; done
PATH=$bin "$bin/bash" "$script"; st=$?
sudo umount /usr/bin/bash
exit $st
