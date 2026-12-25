#!/bin/bash
# inspect.sh LAYER, on Linux: what `brew config` loads, and how it treats a file that can't be loaded.
b=$1/Homebrew/Library/Homebrew
sed -n 1,45p "$b/api.rb"
sed -n 1,170p "$b/brew.rb"
grep -n -A14 "def self.require?\|def require?" -r "$b/extend/kernel.rb" "$b/utils.rb" "$b/commands.rb" "$b/utils/"*.rb | head -60
grep -n -A12 "def self.valid_internal_cmd?" "$b/commands.rb"
grep -rn "fiddle\|libffi" "$b" --include='*.rb' | grep -v "/sorbet/\|/test/" | head -20
