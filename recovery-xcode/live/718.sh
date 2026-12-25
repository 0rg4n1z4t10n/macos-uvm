# Why the VM with the smaller library cache doesn't start: kernel messages on.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down > /dev/null 2>&1; export BOOT_ARGS="serial=3 delay_above_gb=1 nbuf=2048 max_valid_dma_addr=512 -v" LIMIT=60
once slim && g "mount | head -3"
sudo tail -c 5000 vm/serial.log | cut -c1-220; sudo cp vm/serial.log log/718-serial.log; sudo chown "$(id -u)" log/718-serial.log; down
