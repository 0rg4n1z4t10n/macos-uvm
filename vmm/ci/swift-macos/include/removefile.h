// Removing whole folders, written from macOS's manual pages.
#pragma once
#include <stdint.h>

typedef struct _removefile_state *removefile_state_t;
typedef uint32_t removefile_flags_t;
typedef int (*removefile_callback_t)(removefile_state_t state, const char *path, void *context);
enum { REMOVEFILE_RECURSIVE = 1 << 0, REMOVEFILE_KEEP_PARENT = 1 << 1 };
enum { REMOVEFILE_PROCEED = 0, REMOVEFILE_SKIP = 1, REMOVEFILE_STOP = 2 };
enum { REMOVEFILE_STATE_CONFIRM_CALLBACK = 1, REMOVEFILE_STATE_CONFIRM_CONTEXT = 2, REMOVEFILE_STATE_ERROR_CALLBACK = 3, REMOVEFILE_STATE_ERROR_CONTEXT = 4, REMOVEFILE_STATE_ERRNO = 5 };

removefile_state_t removefile_state_alloc(void);
int removefile_state_free(removefile_state_t state);
int removefile_state_get(removefile_state_t state, uint32_t key, void *value);
int removefile_state_set(removefile_state_t state, uint32_t key, const void *value);
int removefile(const char *path, removefile_state_t state, removefile_flags_t flags);
