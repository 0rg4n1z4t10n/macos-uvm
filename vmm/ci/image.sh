# Sourced by live scripts: image NAME [VAR=VALUE]... makes a boot image and times its first boot as NAME-a;
# boot NAME TAG [VAR=VALUE]... times one more boot of it. Images stay in rec-NAME.cdr.
B="$GITHUB_WORKSPACE/vmm/ci"; T="$B/agenttrial.sh"
uc() { sudo python3 "$B/uvmctl.py" --vsock vm "$@"; }
down() { "$B/vm-down.sh" > /dev/null 2>&1; rm -f vm/uvmrec.cdr; }
image() { local k=$1; shift; down; rm -f "rec-$k.cdr"; "$T" "$k-a" REBUILD=1 BOOT_TIMEOUT=100 "$@"; grep -a -E "unpack|No space|Error" vm/vm-up.out; [ -s vm/ready.json ] && ln -f vm/uvmrec.cdr "rec-$k.cdr"; }
boot() { local k=$1 t=$2; shift 2; down; [ -f "rec-$k.cdr" ] || { echo "no image $k"; return; }; ln -f "rec-$k.cdr" vm/uvmrec.cdr; "$T" "$t" BOOT_TIMEOUT=100 "$@"; }
echo "ROW tag                fw kernel  load1  ready    cmd"
