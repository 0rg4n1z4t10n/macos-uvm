#!/bin/bash
. "$(dirname "$0")/../tools/lib.sh"
command -v zed > /dev/null || { echo "SKIP: only in the VM"; exit 0; }
export HOME=$work
check version zed --version
check help zed --help
finish
