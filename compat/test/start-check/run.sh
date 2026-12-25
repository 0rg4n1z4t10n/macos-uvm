#!/bin/bash
# start-check/run.sh VMM_TREE: on Linux, does uvm-start give the VMM what direct-boot.sh gives it, for a base of 11, 10.14 and 10.9, with
# the base's files beside the disk and, as uvm has them, in the VM's folder? The VMM is a stand-in that prints its arguments and settings.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) vmm=$(cd "$1" && pwd) work=$(mktemp -d); trap 'rm -rf "$work"' EXIT; cd "$work"
mkdir -p shim/sys ci; cp "$here/sysctl.h" shim/sys/; ln -s "$vmm/kernel" kernel; ln -s "$vmm/guest" guest
gcc -Wall -Wextra -D_GNU_SOURCE -Dst_mtimespec=st_mtim -Ishim -o ci/uvm-start "$vmm/tools/uvm-start.c"
cp "$vmm"/ci/{direct-boot.sh,stopvmm.sh,uvmctl.py} ci/; sed -i 's/^onevm$/:/' ci/direct-boot.sh
printf '#!/bin/bash\nfor a; do echo "arg $a"; done; env | grep ^UVM_; sleep 1\n' > core; chmod +x core
for v in 11.7.11 10.14.6 10.9.5; do mkdir "base-$v"; echo "{\"macOS\": \"$v\"}" > "base-$v/image.json"; echo media=ABCD > "base-$v/boot-uuid"; echo kc > "base-$v/boot.kc"; echo disk > "base-$v/disk.img"; done
seen() { sed -E "s#$work/$1#VM#g; s#vsock/line(.img)?#LINE#; /SYSTEM_ID/d; s#ci/\.\./kernel#kernel#; s#$work/kernel#kernel#; /^UVM_VMM_CPU_MODEL=\$/d" "$1/serial.log" | sort; }
bad=0
for v in 11.7.11 10.14.6 10.9.5; do for where in disk vm; do for more in "" "NET=1 CPUS=2 MEM=2G DISKS=$work/core:ro MORE_BOOT_ARGS=uvm.layers=1" "UVM_VMM_CPU_MODEL="; do
  rm -rf one two alone; mkdir one two alone; cp "base-$v/disk.img" alone/; image=base-$v/disk.img
  [ $where = disk ] || { image=alone/disk.img; for d in one two; do cp "base-$v"/{boot.kc,boot-uuid,image.json} $d/; done; }
  env $more VMM_CORE="$work/core" ci/direct-boot.sh "$image" one > one.out 2>&1; env $more VMM_CORE="$work/core" ci/uvm-start "$image" two > two.out 2>&1; sleep 0.3
  if diff <(seen one) <(seen two) > d; then echo "PASS: $v, files with the $where ${more:+($more)}"; else echo "FAIL: $v, files with the $where ($more)"; cat d one.out two.out; bad=1; fi
done; done; done
exit $bad
