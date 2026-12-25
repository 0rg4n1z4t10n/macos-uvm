#!/bin/bash
# Builds the kernel of macOS 12.7 as ../11/build.sh does that of 11.7, with this folder's sources.sh and xnu.patch.
# Usage: build.sh WORKDIR      Env: as there
here=$(cd "$(dirname "$0")" && pwd -P)
RELEASE=$here exec "$here/../11/build.sh" "$@"
