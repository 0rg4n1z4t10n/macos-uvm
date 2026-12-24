# mlock works right after the start with the page structs 5 s later, if the limit is raised by what isn't set up yet (memnow -r)? late: the
# same 5 s, but in a thread of its own, so that the thread that becomes the pageout daemon doesn't sleep. Then 1.2 GB for one program at once.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; hfs_disk && build || exit 1
export FIRST=-r MEMNOW=0; TURN=r turns 1 full late; export FIRST="-r 1200" AFTER=240; TURN=u turns 1 full late now; unset FIRST MEMNOW AFTER
TURN=l turns 3 full late now; cat log/rows.txt
