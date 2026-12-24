echo "HOST $(sw_vers -productVersion) $(sw_vers -buildVersion), $(sysctl -n hw.model), $(sysctl -n machdep.cpu.brand_string), $(sysctl -n hw.ncpu) CPUs, $(($(sysctl -n hw.memsize) >> 30)) GB, hv $(sysctl -n kern.hv_support), $(csrutil status)"
"$GITHUB_WORKSPACE/vmm/ci/get-bins.sh" || exit 1
export FW=$OUT/bins OSXKVM=$OUT/bins/oc BOOT_TIMEOUT=150
mkdir -p vm; (cd vm && OSXKVM=$GITHUB_WORKSPACE/osx-kvm "$GITHUB_WORKSPACE/vmm/ci/get-basesystem.sh") || exit 1
echo "recovery image after $SECONDS s"
for tag in a b; do
  "$GITHUB_WORKSPACE/vmm/ci/trial.sh" "$tag" || tail -30 vm/vm-up.out vm/vmm.err
  echo "trial $tag ended at $SECONDS s"
done
"$GITHUB_WORKSPACE/vmm/ci/vmsh.py" 'sw_vers; uname -a; df -h'
