# After a restart: keep what 192 said on the lost Mac, so that 192 knows what not to try again.
[ -f log/192.log ] && ! grep -q '^\[exit ' log/192.log && mv log/192.log "log/192-lost-$(date -u +%H%M).log"
ls log
