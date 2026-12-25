# On a second Mac with the same macOS: is the base the same as 014's, and are the start times? Six starts, live and recovery in turns.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; build && "$B/mkbase.sh" rec > mkbase.log 2>&1 || { tail -20 mkbase.log; exit 1; }
diskutil info / | grep -i "seal\|snapshot"; csrutil authenticated-root status; hostname; sw_vers; sysctl -n machdep.cpu.brand_string
( time "$H/hostbase.sh" recipe ) 2>&1 | grep "kind\|real\|made in"; for f in small full; do FILES=$f "$H/hostbase.sh" recipe $f; done
echo '{"kind": "host-recipe", "build": "24H241", "files": "full", "system": "937c6ddaa1c0d13b52fb6d42fc1f235475d152de9555bc675309d6de36d550f2", "kernel": "de0a024929af4cb287b0933a8ef854e137b08d7fdb1c2c3fe1d1348904dbeb9c"}' > other-mac.json
"$H/hostbase.sh" from other-mac.json && echo "SAME: this Mac makes the base of the other Mac's recipe"
export NET=1 NETKEY=$KEY LIMIT=60
live() { "$H/hostbase.sh" live "$VMDIR"; }
rec() { "$B/direct-boot.sh" rec/disk.img "$VMDIR"; }
once() { boot "$1" "${1%%-*}"; down "$1"; }
once live-0; once rec-0; for r in 1 2 3; do once live-$r; once rec-$r; done
