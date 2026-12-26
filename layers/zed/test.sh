#!/bin/bash
. "$(dirname "$0")/../tools/lib.sh"
command -v zed > /dev/null || { echo "SKIP: only in the VM"; exit 0; }
export HOME=$work ZED_ALLOW_ROOT=true
check version /Volumes/zed/Zed.app/Contents/MacOS/cli --version
check help zed --help
finish
