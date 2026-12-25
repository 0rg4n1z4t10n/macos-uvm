/* cc_macros.h: leave for a label unless a condition holds. */
#ifndef UVM_CC_MACROS_H
#define UVM_CC_MACROS_H

#include <corecrypto/cc_config.h>

#define cc_require(cond, label) do { \
	if (CC_UNLIKELY(!(cond))) { \
		goto label; \
	} \
} while (0)

#endif
