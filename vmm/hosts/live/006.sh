export FW=$OUT/bins OSXKVM=$OUT/bins/oc BOOT_TIMEOUT=150
mkdir -p vm26; export VMDIR=$OUT/vm26
dev=$(diskutil list | awk '/Recovery/ {print $NF; exit}'); echo "recovery volume $dev"
sudo diskutil mount "$dev"; mp=$(diskutil info "$dev" | awk -F': *' '/Mount Point/ {print $2}')
src=$(sudo find "$mp" -maxdepth 3 -name BaseSystem.dmg | head -1); sudo ls -la "$src" "$(dirname "$src")"
sudo cp "$src" vm26/B.dmg && sudo chown "$USER" vm26/B.dmg && hdiutil convert -quiet vm26/B.dmg -format UDTO -o vm26/BaseSystem; rm -f vm26/B.dmg
ls -la vm26
for tag in r26-a r26-b; do
  "$GITHUB_WORKSPACE/vmm/ci/trial.sh" "$tag"; echo "$tag ended at $SECONDS s"
  tail -25 vm26/vm-up.out; tail -5 vm26/vmm.err
done
"$GITHUB_WORKSPACE/vmm/ci/vmsh.py" 'sw_vers; uname -a; df -h'
