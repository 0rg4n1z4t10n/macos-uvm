make -C "$GITHUB_WORKSPACE/vmm/hv" build/uvm-vmm-core 2>&1 | grep -E "error|warning: .*(destroy|release)" | head
echo "HOST $(sw_vers -productVersion), booted $(sysctl -n kern.boottime | sed 's/.*} //'), Spotlight: $(mdutil -s / | tail -1)"
"$GITHUB_WORKSPACE/vmm/ci/get-bins.sh" || exit 1
FW=$OUT/bins UVM_VMM_STOP=tidy "$GITHUB_WORKSPACE/vmm/hosts/startstop.sh" 100
