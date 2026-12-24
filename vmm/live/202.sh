# The fallback, boot 1 of 5: BHYVE-min, OpenCore, boot.efi, macOS up to a command in its shell.
"$GITHUB_WORKSPACE/vmm/ci/trial.sh" fallback-1 PID1=1 FB=0 FWNAME=BHYVE-min BOOT_TIMEOUT=100
"$GITHUB_WORKSPACE/vmm/ci/vmsh.py" -t 20 'echo command ran in boot 1; uname -v'
cp "$OUT"/vm/vmm.err log/vmm-fallback-1.err; cp "$OUT"/vm/vmm-silent.* log/ 2>/dev/null && echo "SILENT: started again"
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
