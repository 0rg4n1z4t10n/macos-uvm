/* cc_macros.h: leave a function through a label when a condition does not hold. */
#ifndef UVM_CC_MACROS_H
#define UVM_CC_MACROS_H

#define cc_require(cond, label) \
	do { \
		if (CC_UNLIKELY(!(cond))) { \
			goto label; \
		} \
	} while (0)

#endif
