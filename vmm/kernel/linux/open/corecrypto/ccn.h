/* ccn.h: big numbers as arrays of machine words. */
#ifndef UVM_CCN_H
#define UVM_CCN_H

#include <corecrypto/cc.h>

typedef uint64_t cc_unit;
typedef size_t cc_size;

#define CCN_LOG2_BITS_PER_UNIT 6
#define CCN_UNIT_BITS ((size_t)1 << CCN_LOG2_BITS_PER_UNIT)
#define CCN_UNIT_MASK (~(cc_unit)0)

/* Units and bytes needed for a number of bits, of bytes and of units. */
#define ccn_nof(nbits) (((nbits) + CCN_UNIT_BITS - 1) / CCN_UNIT_BITS)
#define ccn_nof_size(nbytes) (((nbytes) + sizeof(cc_unit) - 1) / sizeof(cc_unit))
#define ccn_sizeof_n(nunits) ((nunits) * sizeof(cc_unit))
#define ccn_sizeof(nbits) ccn_sizeof_n(ccn_nof(nbits))
#define ccn_sizeof_size(nbytes) ccn_sizeof_n(ccn_nof_size(nbytes))

struct ccrng_state;

#ifdef __cplusplus
extern "C" {
#endif

void ccn_zero(cc_size nunits, cc_unit *cc_counted_by(nunits) r);

#ifdef __cplusplus
}
#endif

#endif
