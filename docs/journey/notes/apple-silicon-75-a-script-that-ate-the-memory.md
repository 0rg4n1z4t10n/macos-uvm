# A script that ate the memory

A reader for APFS trees walked a sealed volume of macOS 27.3.1. In a sealed tree the children are numbered from the tree's root, not from the container's start. The reader didn't know that, took other blocks for nodes and read a count of billions from one of them. It asked for memory until the experiment session's limit ended everything in the sandbox. The Mac itself wasn't in danger: that limit is what it's for.

What changed:

- `arm64-boot-test/lab-tools/hold.c` starts every program of an experiment. It counts the memory of the program and all its children four times a second and ends the group at its own limit, far below the session's. It also ends it after a time limit, keeps an eye on the sum of all jobs and refuses to start when too little is free. macOS has `ulimit -v`, but it refuses to set it, and `taskpolicy -m` counts each program alone.
- `test-hold.sh` checks 16 cases, on Linux and on the Mac: memory in one program, spread over children, in a child that outlives its parent, the time limit, exit codes, two jobs together.
- The reader now has a bound for every number it takes from a disk, a list of blocks it has seen, and an alarm. Six broken disks made on Linux all end it with a message.

A tool that reads a format has to expect a file that isn't in that format, even when we made the file ourselves.
