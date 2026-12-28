#ifndef LAB_COUNT_MAC_H
#define LAB_COUNT_MAC_H
/* What the files of FOLDER take on the disk, in bytes. For one thread at a time, since it remembers where files lie that haven't changed. */
long long count_folder(const char *folder);
/* The same without the blocks that FOLDER's files share with those of OURS, which FOLDER lies in: whoever only copies one of them has taken nothing. */
long long count_folder_in(const char *folder, const char *ours);
#endif
