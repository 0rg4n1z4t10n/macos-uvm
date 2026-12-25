# Homebrew with a libffi for its Ruby, on a /usr/local that uvm-init makes writable.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare git cc homebrew || exit 1
round brew git basics cc homebrew
summary
