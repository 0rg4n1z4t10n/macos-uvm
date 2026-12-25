# The layers, each made in a VM of its own.
. "$GITHUB_WORKSPACE/layers/mac/lib.sh"
mkdir -p "$L/basics/files"; tar -C "$L/basics/files" -xf "$GITHUB_WORKSPACE/basics-built/basics.tar" || exit 1
for t in "basics 64" "node 512" "python 512" "git 256" "go 512" "cc 1024" "rust 1024" "java 512" "cmake 512" "ruby 512" "homebrew 512"; do
  set -- $t; make_layer "$1" "$2"
done
ls -la ./*.img
