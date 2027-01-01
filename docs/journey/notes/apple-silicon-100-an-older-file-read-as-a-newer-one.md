# An older file read as a newer one (1 January 2027)

uvm prepares a base once: it lays Apple's kernel out as it will stand in memory and keeps that on disk, with a small file beside it that says where each place to change lies. That saves work at every start.

Between 0.0.13 and 0.0.14 the program learned two more places. The small file grew by two words, and nothing in it said which form it had. A base made by 0.0.13 would have been read by 0.0.14 with every place after them shifted by two, and the changes would have gone into the wrong spots of the VM's kernel. No test had seen it, because every test makes its base new.

Found while reading the merge for 0.0.14, before it went out. The cure:

1. The file now ends with a mark that holds the number of its form.
2. A base without the right mark isn't used as prepared. It starts from Apple's kernel as before, somewhat slower.
3. Running `uvm recovery base` once makes it anew, and the release notes ask for that.

What is proven: it builds, and the checks on Linux pass. A base of 0.0.13 started by 0.0.14 on a real Mac is still to be tried.

The lesson: whatever one version writes and the next one reads needs its form written into it, from the first day.
