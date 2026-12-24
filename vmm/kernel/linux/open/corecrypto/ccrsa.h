/* ccrsa.h: the RSA public key context. */
#ifndef UVM_CCRSA_H
#define UVM_CCRSA_H

#include <corecrypto/cc.h>
#include <corecrypto/ccn.h>

struct cczp_funcs;

struct ccrsa_pub_ctx {
	cc_size pb_n;
	cc_unit pb_bitlen;
	const struct cczp_funcs *pb_funcs;
	cc_unit pb_ccn[];
};

typedef struct ccrsa_pub_ctx *ccrsa_pub_ctx_t;

/* The numbers behind the header: modulus, its reciprocal (one unit longer), exponent. */
#define ccrsa_pub_ctx_size(mod_nbytes) \
	(sizeof(struct ccrsa_pub_ctx) + 3 * ccn_sizeof_size(mod_nbytes) + ccn_sizeof_n(1))
#define ccrsa_pub_ctx_decl(mod_nbytes, name) \
	cc_ctx_decl(struct ccrsa_pub_ctx, ccrsa_pub_ctx_size(mod_nbytes), name)
#define ccrsa_ctx_n(key) ((key)->pb_n)

#endif
