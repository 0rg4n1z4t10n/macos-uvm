# 4: Firefox as it is, with the kernel's end for exception ports switched off.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare basics firefox || exit 1
have basics firefox
BOOT_EXTRA=thid_should_crash=0 serve port apps basics firefox && { test_layer firefox "thid_should_crash=0"; inside 'dmesg | grep "killed\]" | tail -3'; stop; }
