#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <strings.h>
#include <sys/time.h>
#include <sys/types.h>
#include <sys/stat.h>
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#define __unused __attribute__((unused))
#define st_mtimespec st_mtim
#define st_atimespec st_atim
#define getprogname() "prog"
