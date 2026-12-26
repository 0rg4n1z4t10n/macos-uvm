/* What a macOS version starts with, from toggles.tsv (written by compat/ci/toggles-table.py). toggles.awk does the same for scripts. */
#pragma once
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int
version_order(const char *a, const char *b)
{
	for (;;) {
		char *an, *bn;
		long x = strtol(a, &an, 10), y = strtol(b, &bn, 10);

		if (x != y)
			return x < y ? -1 : 1;
		if (*an != '.' && *bn != '.')
			return 0;
		a = *an == '.' ? an + 1 : "0";
		b = *bn == '.' ? bn + 1 : "0";
	}
}

/* Is VERSION in SPANS ("10.8.5-10.12.6,15.0")? NEWEST, if not NULL, is the last version of the list: a span that ends there goes on. */
static bool
version_in(const char *version, const char *spans, const char *newest)
{
	char span[64];

	for (const char *p = spans; *p != '\0' && *p != '-'; p += *p == ',') {
		size_t len = strcspn(p, ",");
		snprintf(span, sizeof(span), "%.*s", (int)len, p);
		p += len;
		char *high = strchr(span, '-');
		if (high != NULL)
			*high++ = '\0';
		else
			high = span;
		if (version_order(version, span) >= 0 && (version_order(version, high) <= 0 || (newest != NULL && version_order(high, newest) == 0)))
			return true;
	}
	return false;
}

/* VERSION may be "", for a base that doesn't say: it counts as the newest one of the list.
 * Sets each setting of WHEN ("start" or "image") that isn't in the environment. An empty one is set to nothing. False: no list.
 * Of several lines with one setting the last that is on counts; those of UVM_VMM_SET and BOOT_ARGS go together. */
static bool
toggles_set(const char *file, const char *version, const char *when)
{
	enum { MOST = 64 };
	char line[1024], newest[32] = "0", *names[MOST], *values[MOST];
	int n = 0;
	FILE *f = fopen(file, "r");

	if (f == NULL)
		return false;
	for (int pass = 0; pass < 2; pass++) {
		while (fgets(line, sizeof(line), f) != NULL) {
			char *field[9], *p = line;
			int i;

			if (pass == 0 && strncmp(line, "#NEWEST\t", 8) == 0)
				sscanf(line + 8, "%31s", newest);
			if (*version == '\0')
				version = newest;
			if (pass == 0 || *line == '#')
				continue;
			line[strcspn(line, "\n")] = '\0';
			for (i = 0; i < 9 && p != NULL; i++)
				field[i] = strsep(&p, "\t");
			if (i < 9 || strcmp(field[2], when) != 0)
				continue;
			bool on = version_in(version, field[6], strcmp(field[1], "speed") != 0 || atoi(version) == atoi(newest) ? newest : NULL);
			const char *value = field[on ? 4 : 5];
			const char *between = strcmp(field[3], "BOOT_ARGS") == 0 ? " " : ",";
			value = strcmp(value, "-") == 0 ? "" : value;
			for (i = 0; i < n && strcmp(names[i], field[3]) != 0; i++)
				;
			bool first = i == n;
			if (first) {
				if (n == MOST)
					continue;
				names[n] = strdup(field[3]);
				values[n++] = strdup("");
			}
			char *all;
			if (strcmp(field[3], "UVM_VMM_SET") != 0 && strcmp(field[3], "BOOT_ARGS") != 0)
				all = strdup(on || first ? value : values[i]);
			else if (asprintf(&all, "%s%s%s", values[i], *values[i] != '\0' && *value != '\0' ? between : "", value) < 0)
				all = NULL;
			free(values[i]);
			values[i] = all;
		}
		rewind(f);
	}
	fclose(f);
	for (int i = 0; i < n; i++) {
		setenv(names[i], values[i] != NULL ? values[i] : "", 0);
		free(names[i]);
		free(values[i]);
	}
	return true;
}
