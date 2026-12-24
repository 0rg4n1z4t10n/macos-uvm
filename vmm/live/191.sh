#now
# 190 waits for a build that doesn't exist (a README line had changed the folder's hash): end that wait and fetch the build there is.
pkill -f ci/get-bins.sh; sleep 1
"$GITHUB_WORKSPACE/vmm/ci/get-bins.sh"
