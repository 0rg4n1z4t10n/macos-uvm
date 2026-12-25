#!/bin/bash
# inspect.sh LAYER, on Linux: how Homebrew decides whether root may run it, and which Git it takes.
b=$1/Homebrew/Library/Homebrew
sed -n 185,232p "$b/brew.sh"
grep -n "HOMEBREW_GIT\b\|HOMEBREW_GIT_PATH\|working Git\|git_version\|check-run-command-as-root" -r "$b/brew.sh" "$b/utils" "$b/shims/shared/git" "$b/env_config.rb" | head -40
grep -n -B12 -A12 "working Git" "$b/brew.sh"
cat "$b/shims/shared/git"
