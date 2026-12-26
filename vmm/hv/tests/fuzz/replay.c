/* Runs a target on the files and directories named, without libFuzzer. */
#include "fuzz.h"
#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <unistd.h>

static int inputs;

static int by_name(const struct dirent **a, const struct dirent **b) { return (strcmp((*a)->d_name, (*b)->d_name)); }

static void
replay(const char *path)
{
	struct dirent **e;
	struct stat st;
	uint8_t *data;
	char name[4096];
	FILE *f;
	size_t len;
	int n;

	if (stat(path, &st) != 0) {
		dprintf(2, "%s: missing\n", path);
		exit(1);
	}
	if (S_ISDIR(st.st_mode)) {
		n = scandir(path, &e, NULL, by_name);
		for (int i = 0; i < n; i++) {
			if (e[i]->d_name[0] != '.') {
				snprintf(name, sizeof(name), "%s/%s", path, e[i]->d_name);
				replay(name);
			}
			free(e[i]);
		}
		free(e);
		return;
	}
	f = fopen(path, "rb");
	data = malloc((size_t)st.st_size + 1);
	len = fread(data, 1, (size_t)st.st_size, f);
	fclose(f);
	/* A copy of the exact size, so that reading past it is caught. */
	uint8_t *exact = malloc(len ? len : 1);
	memcpy(exact, data, len);
	free(data);
	if (getenv("FUZZ_VERBOSE") != NULL)
		dprintf(2, "%s\n", path);
	alarm(20);
	LLVMFuzzerTestOneInput(exact, len);
	alarm(0);
	free(exact);
	inputs++;
}

int
main(int argc, char **argv)
{
	LLVMFuzzerInitialize(&argc, &argv);
	for (int i = 1; i < argc; i++)
		replay(argv[i]);
	dprintf(1, "%d inputs\n", inputs);
	_exit(0);
}
