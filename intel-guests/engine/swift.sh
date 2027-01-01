#!/bin/bash
# swift.sh OUT: Swift's own Docker image for both processors, unpacked, for build-linux.sh.
set -euo pipefail
image=docker.io/library/swift:6.2.4-noble
for a in amd64 arm64; do
	mkdir -p "$1/$a"
	docker pull -q --platform linux/$a $image
	id=$(docker create --platform linux/$a $image)
	docker export "$id" | tar -x -C "$1/$a" --exclude='dev/*' --no-same-owner usr lib
	docker rm "$id" > /dev/null
done
