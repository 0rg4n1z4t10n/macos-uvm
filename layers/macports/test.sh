#!/bin/bash
. "$(dirname "$0")/../tools/lib.sh"
command -v macports-setup > /dev/null || { echo "SKIP: only in the VM"; exit 0; }
check setup macports-setup
check version port version
if [ "${NET:-1}" = 1 ]; then
  LIMIT=400
  check sync port -v sync
  check search port search --name --exact jq
  check install port -N -b install jq
  same jq 2 /opt/local/bin/jq -n 1+1
fi
finish
