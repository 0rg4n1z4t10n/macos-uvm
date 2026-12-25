#now
# The iPhone's start with all of iOS's services: how far it is.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
g -t 20 'tail -3 /tmp/bs.txt; cut -c1-150 /tmp/profile.txt | tail -34'
