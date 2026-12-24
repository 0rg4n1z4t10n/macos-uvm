echo "HOST $(sw_vers -productVersion), booted $(sysctl -n kern.boottime | sed 's/.*} //'), Spotlight: $(mdutil -s / | tail -1)"
"$GITHUB_WORKSPACE/vmm/ci/get-bins.sh" || exit 1
export FW=$OUT/bins
"$GITHUB_WORKSPACE/vmm/hosts/startstop.sh" 100
