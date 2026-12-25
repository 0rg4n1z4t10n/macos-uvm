#pragma once

#include <stddef.h>

enum kc_trim_what {
	KC_TRIM_KEXT,		/* a whole entry that has IOKitPersonalities; name is NULL */
	KC_TRIM_LIBRARY,	/* a whole entry without; name is NULL */
	KC_TRIM_PERSONALITY,	/* one personality; name is its IOProviderClass or NULL */
	KC_TRIM_KEY,		/* one key the kernel does not read; name is the key */
	KC_TRIM_WAIT,		/* a personality's IOResourceMatch if it is IOBSD; name is its IOClass or NULL */
	KC_TRIM_SECURITY,	/* a whole entry that the kernel loads by itself since it's an AppleSecurityExtension; name is NULL */
	KC_TRIM_GONE,		/* not a question: this entry is out; name is NULL */
};

/* Nonzero: this may go. The strings are not terminated. */
typedef int (*kc_trim_fn)(void *ctx, enum kc_trim_what what, const char *bundle, size_t bundle_len,
    const char *name, size_t name_len);

size_t kc_trim_prelink_info(char *xml, size_t len, kc_trim_fn may_go, void *ctx);
