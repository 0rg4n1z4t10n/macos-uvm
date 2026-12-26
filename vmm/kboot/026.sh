# OSKext::removeKextBootstrap ends by freeing the boot collection's shared __LINKEDIT
# (jettisonFileSetLinkeditSegment); OpenCore's DisableLinkeditJettison quirk skips exactly that on the
# firmware path. keepsyms=1 skips it too: does kcboot get past the stall?
cd "$OUT"
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
"$T" kcboot-keepsyms PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W BOOT_TIMEOUT=60 KCBOOT=1 BOOT_ARGS="serial=3 keepsyms=1"
s="${LOGDIR:-log}/serial-kcboot-keepsyms.log"
grep -anE "Copyright|BSD root|launchd|init|panic" "$s" | head -20
tail -c 1500 "$s"
