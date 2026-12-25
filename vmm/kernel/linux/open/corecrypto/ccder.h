/* ccder.h: the DER cursor that CoreEntitlements keeps in its context. */
#ifndef UVM_CCDER_H
#define UVM_CCDER_H

#include <corecrypto/cc.h>

typedef unsigned long ccder_tag;

typedef struct ccder_read_blob {
	const uint8_t *cc_ended_by(der_end) der;
	const uint8_t *der_end;
} ccder_read_blob;

#endif
