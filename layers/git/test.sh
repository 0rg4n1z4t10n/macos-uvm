#!/bin/bash
. "$(dirname "$0")/../tools/lib.sh"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com HOME=$work
check version git --version
check lfs-version git lfs version
check init git init -q -b master repo
cd repo
echo one > a.txt; git add a.txt
check commit git commit -qm first
git checkout -qb side; echo two > b.txt; git add b.txt; git commit -qm second; git checkout -q master
check merge git merge --no-ff -m merge side
same log 3 git rev-list --count HEAD
check rebase-script git submodule status
check lfs-install git lfs install --local
git lfs track '*.bin' > /dev/null; head -c 100000 /dev/urandom > big.bin
git add .gitattributes big.bin; git commit -qm big
same lfs-pointer "size 100000" git cat-file -p HEAD:big.bin
check fsck git fsck
check worktree git clone -q . ../copy
if [ "${NET:-1}" = 1 ]; then
  check https-clone git clone -q --depth 1 https://github.com/0rg4n1z4t10n/macos-uvm.git ../uvm
fi
finish
