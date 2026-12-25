# The unit tests of folders, ports and vsock on macOS, after what 001 found: fallocate on a file open to read, a client while no
# file is left, and many connections at once.
perl -e 'alarm shift; exec @ARGV' 300 "$GITHUB_WORKSPACE/vmm/hv/tests/mac.sh" 2>&1 | grep -E "^==|CHECK|FAIL|failed|passed|: ok|echo of|round trip" | tail -40
