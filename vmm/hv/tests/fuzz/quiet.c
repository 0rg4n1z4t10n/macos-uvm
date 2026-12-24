#include "fuzz.h"
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

/* Set by whichever sanitizer is in the build. */
__attribute__((weak)) void __sanitizer_set_death_callback(void (*fn)(void));

static char last[2048];
static size_t at;

/* Devices reject bad requests with a message; keep only the latest. */
static ssize_t
keep(void *c, const char *b, size_t n)
{
	(void)c;
	for (size_t i = 0; i < n; i++)
		last[__atomic_fetch_add(&at, 1, __ATOMIC_RELAXED) % sizeof(last)] = b[i];
	return ((ssize_t)n);
}

static void
say(void)
{
	size_t start = at > sizeof(last) ? at % sizeof(last) : 0;

	dprintf(2, "last output of the devices:\n");
	(void)!write(2, last + start, (at > sizeof(last) ? sizeof(last) : at) - start);
	(void)!write(2, last, start);
	dprintf(2, "\n");
}

void
__assert_fail(const char *what, const char *file, unsigned line, const char *fn)
{
	dprintf(2, "%s:%u: %s: assertion failed: %s\n", file, line, fn, what);
	abort();
}

/* stdout and stderr as the devices see them; sanitizers write to fd 2. */
void
fuzz_quiet(void)
{
	cookie_io_functions_t io = { .write = keep };

	if (getenv("FUZZ_VERBOSE") != NULL)
		return;
	stdout = fopencookie(NULL, "w", io);
	stderr = fopencookie(NULL, "w", io);
	setvbuf(stdout, NULL, _IONBF, 0);
	setvbuf(stderr, NULL, _IONBF, 0);
	if (__sanitizer_set_death_callback != NULL)
		__sanitizer_set_death_callback(say);
}
