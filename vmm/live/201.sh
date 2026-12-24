# Setup, repeated when the session goes on on another Mac: the VMM that the direct boot uses, and the firmware.
sudo mdutil -a -i off > /dev/null 2>&1
git -C "$GITHUB_WORKSPACE" log -1 --format='%h %s'
make -C "$GITHUB_WORKSPACE/vmm/hv" -j4 > log/make.txt 2>&1 || { grep -A3 error log/make.txt | head -40; exit 1; }
"$GITHUB_WORKSPACE/vmm/ci/get-bins.sh"
