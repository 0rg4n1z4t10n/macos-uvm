#pragma once
#include <stdbool.h>

/* Several starts share a version's folder. One at a time makes files in it, and none deletes it while another uses it. The locks go with the program that has them. */
int use_begin(const char *folder);        /* for as long as this program runs */
int use_making(const char *folder);       /* waits until no other makes files there. Give the result to use_made */
void use_made(int lock);
bool use_none(const char *folder);        /* nobody uses it, and nobody can begin to until this program ends */
/* Whether a program of this user has one of these files open or mapped, also one that knows nothing of the locks. */
bool use_open(const char *const *files, int n);
