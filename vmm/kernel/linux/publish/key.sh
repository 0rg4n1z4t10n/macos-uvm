#!/bin/bash
# Prints the tag of the published kernels that belong to this checkout: it changes with whatever goes into them.
set -euo pipefail
cd "$(dirname "$0")/.."
files() {
	git ls-tree -r HEAD open files init tests publish/pack.py publish/check.py build.sh setup.sh variant.sh ../build-xnu.sh ../patches ../include
	git ls-tree -r HEAD proposals/ | grep '\.patch$'
}
echo "test-kernel-$(files | sha256sum | cut -c1-12)"
