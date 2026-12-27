#!/bin/bash
# each.sh BUILD...: kernels.py for each build
for b; do python3 kernels.py "$b" || echo "failed $b"; done
